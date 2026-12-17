import CoreFoundation
import CryptoKit
import Foundation

/// 音乐元数据与歌词增强服务：
/// 1. 封面：通过苹果 iTunes Search 公开免 Key 接口匹配 600×600 高清专辑封面；
/// 2. 歌词：三级优先级 —— 115 同目录 `.lrc` 文件 → LRCLIB 开源歌词库 → 网易云公开歌词接口（含译文合并）。
actor MusicMetadataService {
    static let shared = MusicMetadataService()

    private struct CachedLyrics: Codable {
        let lines: [CachedLine]
        let source: String

        struct CachedLine: Codable {
            let time: TimeInterval
            let text: String
            let translation: String?
        }
    }

    private let session: URLSession
    private let cacheDirectory: URL
    private var artworkCache: [String: String] = [:]
    private var artworkMisses = Set<String>()
    private var inFlightArtwork: [String: Task<String?, Never>] = [:]
    private var inFlightLyrics: [String: Task<[MusicLyricLine], Never>] = [:]

    init(session: URLSession? = nil, cacheDirectory: URL? = nil) {
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.default
            config.timeoutIntervalForRequest = 10
            config.timeoutIntervalForResource = 15
            config.httpAdditionalHeaders = [
                "User-Agent": "HPlayer/1.4 (iOS; Lossless Music)"
            ]
            self.session = URLSession(configuration: config)
        }
        if let cacheDirectory {
            self.cacheDirectory = cacheDirectory
        } else {
            let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.cacheDirectory = caches.appendingPathComponent("HPlayerMusicCache", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: self.cacheDirectory, withIntermediateDirectories: true)
    }

    // MARK: 专辑封面匹配（iTunes Search API，免 Key）

    func fetchArtworkURL(for track: MusicTrack, force: Bool = false) async -> String? {
        if !force, let existing = track.artworkURL, !existing.isEmpty {
            return existing
        }
        let cacheKey = Self.artworkLookupKey(for: track)
        guard !cacheKey.isEmpty else { return nil }
        if !force {
            if let hit = artworkCache[cacheKey] { return hit }
            if artworkMisses.contains(cacheKey) { return nil }
        }
        if let running = inFlightArtwork[cacheKey] {
            return await running.value
        }

        let task = Task<String?, Never> {
            await self.queryITunesArtwork(for: track)
        }
        inFlightArtwork[cacheKey] = task
        let result = await task.value
        inFlightArtwork.removeValue(forKey: cacheKey)

        if let result, !result.isEmpty {
            artworkCache[cacheKey] = result
            artworkMisses.remove(cacheKey)
        } else {
            artworkMisses.insert(cacheKey)
        }
        return result
    }

    private static func artworkLookupKey(for track: MusicTrack) -> String {
        let artist = track.artist.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let album = track.album.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let title = track.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !album.isEmpty {
            return "alb:\(artist)|\(album)"
        }
        return "trk:\(artist)|\(title)"
    }

    private func queryITunesArtwork(for track: MusicTrack) async -> String? {
        var queries: [(term: String, entity: String)] = []
        let artist = track.artist.trimmingCharacters(in: .whitespacesAndNewlines)
        let album = track.album.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = track.title.trimmingCharacters(in: .whitespacesAndNewlines)

        if !artist.isEmpty && !album.isEmpty {
            queries.append(("\(artist) \(album)", "album"))
        }
        if !artist.isEmpty && !title.isEmpty {
            queries.append(("\(artist) \(title)", "song"))
        } else if !title.isEmpty {
            queries.append((title, "song"))
        }

        for query in queries {
            for country in ["CN", "US"] {
                if let url = await searchITunes(term: query.term, entity: query.entity, country: country) {
                    return url
                }
            }
        }
        return nil
    }

    private func searchITunes(term: String, entity: String, country: String) async -> String? {
        guard var components = URLComponents(string: "https://itunes.apple.com/search") else { return nil }
        components.queryItems = [
            URLQueryItem(name: "term", value: term),
            URLQueryItem(name: "entity", value: entity),
            URLQueryItem(name: "country", value: country),
            URLQueryItem(name: "limit", value: "3"),
        ]
        guard let url = components.url else { return nil }
        do {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let results = json["results"] as? [[String: Any]] else { return nil }
            for item in results {
                if let raw = item["artworkUrl100"] as? String, !raw.isEmpty {
                    return raw
                        .replacingOccurrences(of: "100x100bb", with: "600x600bb")
                        .replacingOccurrences(of: "100x100-", with: "600x600-")
                }
            }
        } catch {
            return nil
        }
        return nil
    }

    // MARK: 同步滚动歌词（115 同目录 LRC → LRCLIB → 网易云公开接口）

    func fetchLyrics(for track: MusicTrack, client: Direct115Client?, forceRefresh: Bool = false) async -> [MusicLyricLine] {
        let key = track.pickCode.isEmpty ? "\(track.artist)|\(track.title)" : track.pickCode
        if !forceRefresh, let cached = readLyricsCache(key: key), !cached.isEmpty {
            return cached
        }
        if let running = inFlightLyrics[key] {
            return await running.value
        }

        let task = Task<[MusicLyricLine], Never> {
            // 1. 优先读取 115 同目录的同名 .lrc 文件
            if let lrcPickCode = track.lrcPickCode, !lrcPickCode.isEmpty, let client {
                if let text = await self.fetch115LRC(pickCode: lrcPickCode, client: client) {
                    let parsed = MusicLRCParser.parse(text)
                    if !parsed.isEmpty {
                        self.writeLyricsCache(key: key, lines: parsed, source: "115-lrc")
                        return parsed
                    }
                }
            }
            // 2. 查询 LRCLIB 免费开源同步歌词库
            let lrclibLines = await self.fetchLRCLIB(track: track)
            if !lrclibLines.isEmpty {
                self.writeLyricsCache(key: key, lines: lrclibLines, source: "lrclib")
                return lrclibLines
            }
            // 3. 兜底查询网易云公开歌词接口（对中文歌覆盖率高，支持译文合并）
            let neteaseLines = await self.fetchNeteasePublicLyrics(track: track)
            if !neteaseLines.isEmpty {
                self.writeLyricsCache(key: key, lines: neteaseLines, source: "netease")
                return neteaseLines
            }
            return []
        }

        inFlightLyrics[key] = task
        let lines = await task.value
        inFlightLyrics.removeValue(forKey: key)
        return lines
    }

    private func fetch115LRC(pickCode: String, client: Direct115Client) async -> String? {
        do {
            let resolved = try await client.originalStream(pickCode: pickCode)
            var request = URLRequest(url: resolved.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
            for (header, value) in resolved.headers {
                request.setValue(value, forHTTPHeaderField: header)
            }
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  !data.isEmpty, data.count <= 2 * 1_048_576 else { return nil }
            return Self.decodeText(data)
        } catch {
            return nil
        }
    }

    private func fetchLRCLIB(track: MusicTrack) async -> [MusicLyricLine] {
        let title = track.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return [] }
        let artist = track.artist.trimmingCharacters(in: .whitespacesAndNewlines)

        // 先精确匹配 /api/get
        if !artist.isEmpty, var components = URLComponents(string: "https://lrclib.net/api/get") {
            var items = [
                URLQueryItem(name: "track_name", value: title),
                URLQueryItem(name: "artist_name", value: artist),
            ]
            if !track.album.isEmpty {
                items.append(URLQueryItem(name: "album_name", value: track.album))
            }
            if let duration = track.duration, duration > 10 {
                items.append(URLQueryItem(name: "duration", value: String(Int(duration.rounded()))))
            }
            components.queryItems = items
            if let url = components.url, let synced = await requestLRCLIBSingle(url) {
                let parsed = MusicLRCParser.parse(synced)
                if !parsed.isEmpty { return parsed }
            }
        }

        // 回退模糊搜索 /api/search
        guard var searchComp = URLComponents(string: "https://lrclib.net/api/search") else { return [] }
        let query = artist.isEmpty ? title : "\(artist) \(title)"
        searchComp.queryItems = [URLQueryItem(name: "q", value: query)]
        guard let url = searchComp.url else { return [] }
        do {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let array = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
            let targetDuration = track.duration
            let sorted = array.sorted { lhs, rhs in
                let d1 = (lhs["duration"] as? Double) ?? 0
                let d2 = (rhs["duration"] as? Double) ?? 0
                if let targetDuration {
                    return abs(d1 - targetDuration) < abs(d2 - targetDuration)
                }
                return false
            }
            for item in sorted {
                if let synced = item["syncedLyrics"] as? String, !synced.isEmpty {
                    let parsed = MusicLRCParser.parse(synced)
                    if !parsed.isEmpty { return parsed }
                }
            }
        } catch {
            return []
        }
        return []
    }

    private func requestLRCLIBSingle(_ url: URL) async -> String? {
        do {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let dict = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let synced = dict["syncedLyrics"] as? String, !synced.isEmpty else { return nil }
            return synced
        } catch {
            return nil
        }
    }

    private func fetchNeteasePublicLyrics(track: MusicTrack) async -> [MusicLyricLine] {
        let title = track.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return [] }
        let artist = track.artist.trimmingCharacters(in: .whitespacesAndNewlines)
        let keyword = artist.isEmpty ? title : "\(artist) \(title)"

        guard var searchComp = URLComponents(string: "https://music.163.com/api/search/get/web") else { return [] }
        searchComp.queryItems = [
            URLQueryItem(name: "s", value: keyword),
            URLQueryItem(name: "type", value: "1"),
            URLQueryItem(name: "offset", value: "0"),
            URLQueryItem(name: "total", value: "true"),
            URLQueryItem(name: "limit", value: "5"),
        ]
        guard let searchURL = searchComp.url else { return [] }
        do {
            var searchReq = URLRequest(url: searchURL)
            searchReq.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")
            let (data, response) = try await session.data(for: searchReq)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let result = json["result"] as? [String: Any],
                  let songs = result["songs"] as? [[String: Any]], !songs.isEmpty else { return [] }

            let chosen = Self.pickBestSong(songs: songs, title: title, artist: artist, duration: track.duration)
            guard let songID = (chosen?["id"] as? NSNumber)?.int64Value ?? (chosen?["id"] as? Int64) else { return [] }

            guard let lyricURL = URL(string: "https://music.163.com/api/song/lyric?id=\(songID)&lv=1&tv=1") else { return [] }
            var lyricReq = URLRequest(url: lyricURL)
            lyricReq.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")
            let (lData, lResp) = try await session.data(for: lyricReq)
            guard let lHttp = lResp as? HTTPURLResponse, (200..<300).contains(lHttp.statusCode),
                  let lJson = try JSONSerialization.jsonObject(with: lData) as? [String: Any],
                  let lrc = (lJson["lrc"] as? [String: Any])?["lyric"] as? String, !lrc.isEmpty else { return [] }
            let tlyric = (lJson["tlyric"] as? [String: Any])?["lyric"] as? String
            return MusicLRCParser.merge(primary: lrc, translation: tlyric)
        } catch {
            return []
        }
    }

    private static func pickBestSong(songs: [[String: Any]], title: String, artist: String, duration: Double?) -> [String: Any]? {
        let lowerTitle = title.lowercased()
        let lowerArtist = artist.lowercased()
        return songs.max { a, b in
            scoreSong(a, title: lowerTitle, artist: lowerArtist, duration: duration)
                < scoreSong(b, title: lowerTitle, artist: lowerArtist, duration: duration)
        }
    }

    private static func scoreSong(_ song: [String: Any], title: String, artist: String, duration: Double?) -> Int {
        var score = 0
        let name = ((song["name"] as? String) ?? "").lowercased()
        if name == title { score += 50 }
        else if name.contains(title) || title.contains(name) { score += 20 }

        if !artist.isEmpty, let artists = song["artists"] as? [[String: Any]] {
            let names = artists.compactMap { ($0["name"] as? String)?.lowercased() }
            if names.contains(where: { $0 == artist || $0.contains(artist) || artist.contains($0) }) {
                score += 40
            }
        }
        if let duration, let ms = (song["duration"] as? NSNumber)?.doubleValue, ms > 0 {
            let diff = abs(ms / 1000.0 - duration)
            if diff < 3 { score += 25 }
            else if diff < 10 { score += 10 }
        }
        return score
    }

    // MARK: 编码与本地缓存

    static func decodeText(_ data: Data) -> String? {
        if let utf8 = String(data: data, encoding: .utf8) { return utf8 }
        if let utf16 = String(data: data, encoding: .utf16) { return utf16 }
        let gbEncoding = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        if let gb = String(data: data, encoding: String.Encoding(rawValue: gbEncoding)) { return gb }
        return String(data: data, encoding: .isoLatin1)
    }

    private func lyricsCacheURL(for key: String) -> URL {
        let digest = SHA256.hash(data: Data(key.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
        return cacheDirectory.appendingPathComponent("lrc-\(digest).json")
    }

    private func readLyricsCache(key: String) -> [MusicLyricLine]? {
        let url = lyricsCacheURL(for: key)
        guard let data = try? Data(contentsOf: url),
              let cached = try? JSONDecoder().decode(CachedLyrics.self, from: data) else { return nil }
        return cached.lines.enumerated().map { idx, item in
            MusicLyricLine(id: idx, time: item.time, text: item.text, translation: item.translation)
        }
    }

    private func writeLyricsCache(key: String, lines: [MusicLyricLine], source: String) {
        let payload = CachedLyrics(
            lines: lines.map { .init(time: $0.time, text: $0.text, translation: $0.translation) },
            source: source
        )
        guard let data = try? JSONEncoder().encode(payload) else { return }
        try? data.write(to: lyricsCacheURL(for: key), options: .atomic)
    }
}
