import MediaPlayer
import XCTest
@testable import HPlayer

final class MusicLibraryTests: XCTestCase {

    // MARK: - 音频格式识别

    func testP115FileRecognizesLosslessAndLossyAudioWithoutAffectingVideos() {
        let flac = P115File(id: "1", parentId: "0", name: "01. 晴天.flac", isDir: false, kind: "flac", size: 35_000_000, pickCode: "pc1", sha1: "", updatedAt: "", thumbUrl: "")
        let ape = P115File(id: "2", parentId: "0", name: "渡口.APE", isDir: false, kind: "", size: 42_000_000, pickCode: "pc2", sha1: "", updatedAt: "", thumbUrl: "")
        let dsf = P115File(id: "3", parentId: "0", name: "Hotel California.dsf", isDir: false, kind: "", size: 180_000_000, pickCode: "pc3", sha1: "", updatedAt: "", thumbUrl: "")
        let mp3 = P115File(id: "4", parentId: "0", name: "夜曲.mp3", isDir: false, kind: "audio", size: 9_000_000, pickCode: "pc4", sha1: "", updatedAt: "", thumbUrl: "")
        let video = P115File(id: "5", parentId: "0", name: "concert.mkv", isDir: false, kind: "video", size: 900_000_000, pickCode: "pc5", sha1: "", updatedAt: "", thumbUrl: "")
        let dir = P115File(id: "6", parentId: "0", name: "FLAC合集", isDir: true, kind: "folder", size: 0, pickCode: "", sha1: "", updatedAt: "", thumbUrl: "")
        let lrc = P115File(id: "7", parentId: "0", name: "01. 晴天.lrc", isDir: false, kind: "lrc", size: 2_048, pickCode: "pc7", sha1: "", updatedAt: "", thumbUrl: "")

        XCTAssertTrue(flac.isAudio)
        XCTAssertTrue(flac.isLosslessAudio)
        XCTAssertEqual(flac.audioFormatBadge, "FLAC")

        XCTAssertTrue(ape.isAudio)
        XCTAssertTrue(ape.isLosslessAudio)
        XCTAssertEqual(ape.audioFormatBadge, "APE")

        XCTAssertTrue(dsf.isAudio)
        XCTAssertTrue(dsf.isLosslessAudio)
        XCTAssertEqual(dsf.audioFormatBadge, "DSD")

        XCTAssertTrue(mp3.isAudio)
        XCTAssertFalse(mp3.isLosslessAudio)
        XCTAssertEqual(mp3.audioFormatBadge, "MP3")

        XCTAssertFalse(video.isAudio)
        XCTAssertFalse(dir.isAudio)
        XCTAssertFalse(lrc.isAudio)
        XCTAssertTrue(lrc.isLyricsFile)
    }

    // MARK: - 曲名与专辑目录解析

    func testMusicFileNameParserExtractsTrackArtistAlbumAndStripsQualityTags() {
        let p1 = MusicFileNameParser.parse(
            fileName: "01. 周杰伦 - 晴天 [FLAC 24bit-96kHz].flac",
            folderName: "无损音乐"
        )
        XCTAssertEqual(p1.trackNumber, 1)
        XCTAssertEqual(p1.artist, "周杰伦")
        XCTAssertEqual(p1.title, "晴天")
        XCTAssertEqual(p1.album, "")

        let p2 = MusicFileNameParser.parse(
            fileName: "05 - 晴天.flac",
            folderName: "周杰伦 - 叶惠美 (2003) [FLAC]"
        )
        XCTAssertEqual(p2.trackNumber, 5)
        XCTAssertEqual(p2.artist, "周杰伦")
        XCTAssertEqual(p2.title, "晴天")
        XCTAssertEqual(p2.album, "叶惠美")

        let p3 = MusicFileNameParser.parse(
            fileName: "CD1-03. 富士山下 (Live).ape",
            folderName: "陈奕迅 - What's Going On"
        )
        XCTAssertEqual(p3.trackNumber, 3)
        XCTAssertEqual(p3.artist, "陈奕迅")
        XCTAssertEqual(p3.title, "富士山下 (Live)")
        XCTAssertEqual(p3.album, "What's Going On")
    }

    // MARK: - 实时无损音频规格

    func testMusicAudioSpecClassificationAndFormatting() {
        let hiRes = MusicAudioSpec(codec: "FLAC", sampleRate: 96_000, bitDepth: 24, bitrateKbps: 2840, channels: 2)
        XCTAssertTrue(hiRes.isHiRes)
        XCTAssertTrue(hiRes.isLosslessCodec)
        XCTAssertEqual(hiRes.tierLabel, "Hi-Res")
        XCTAssertEqual(hiRes.technicalSummary, "24-bit / 96 kHz · 2840 kbps")

        let cd = MusicAudioSpec(codec: "FLAC", sampleRate: 44_100, bitDepth: 16, bitrateKbps: 920, channels: 2)
        XCTAssertFalse(cd.isHiRes)
        XCTAssertTrue(cd.isLosslessCodec)
        XCTAssertEqual(cd.tierLabel, "无损")
        XCTAssertEqual(cd.technicalSummary, "16-bit / 44.1 kHz · 920 kbps")

        XCTAssertNil(MusicAudioSpec.inferBitDepth(fromSampleFormat: "fltp", codec: "MP3"))
        XCTAssertEqual(MusicAudioSpec.inferBitDepth(fromSampleFormat: "s24", codec: "FLAC"), 24)
    }

    // MARK: - LRC 同步歌词解析

    func testLRCParserParsesMultiTimestampsTranslationsAndActiveLine() {
        let raw = """
        [ti:晴天]
        [ar:周杰伦]
        [00:02.50][00:30.00]故事的小黄花
        [00:02.50]The little yellow flower of the story
        [00:10.00]从出生那年就飘着
        """
        let lines = MusicLRCParser.parse(raw)
        XCTAssertEqual(lines.count, 3)
        XCTAssertEqual(lines[0].time, 2.5, accuracy: 0.01)
        XCTAssertEqual(lines[0].text, "故事的小黄花")
        XCTAssertEqual(lines[0].translation, "The little yellow flower of the story")
        XCTAssertEqual(lines[1].text, "从出生那年就飘着")
        XCTAssertEqual(lines[2].time, 30.0, accuracy: 0.01)

        XCTAssertNil(MusicLRCParser.activeLineIndex(at: 1.0, in: lines))
        XCTAssertEqual(MusicLRCParser.activeLineIndex(at: 2.6, in: lines), 0)
        XCTAssertEqual(MusicLRCParser.activeLineIndex(at: 12.0, in: lines), 1)
        XCTAssertEqual(MusicLRCParser.activeLineIndex(at: 45.0, in: lines), 2)
    }

    // MARK: - 曲库存储与持久化

    @MainActor
    func testMusicLibraryStoreIsolatesAccountsPersistsAndAggregatesAlbums() {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MusicStoreTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = MusicLibraryStore(directory: tempDir)
        store.selectAccount("device:1001")

        let f1 = P115File(id: "11", parentId: "200", name: "01. 晴天.flac", isDir: false, kind: "audio", size: 30_000_000, pickCode: "pc-a", sha1: "s1", updatedAt: "", thumbUrl: "")
        let f2 = P115File(id: "12", parentId: "200", name: "02. 东风破.flac", isDir: false, kind: "audio", size: 32_000_000, pickCode: "pc-b", sha1: "s2", updatedAt: "", thumbUrl: "")
        let t1 = MusicTrack(file: f1, folderName: "周杰伦 - 叶惠美", lrcPickCode: "lrc-a")
        let t2 = MusicTrack(file: f2, folderName: "周杰伦 - 叶惠美", lrcPickCode: nil)

        let added = store.upsert([t1, t2], replacingFolders: [MusicSavedFolder(id: "200", name: "周杰伦 - 叶惠美")])
        XCTAssertEqual(added, 2)
        XCTAssertEqual(store.losslessCount, 2)
        XCTAssertEqual(store.albums.count, 1)
        XCTAssertEqual(store.artists.count, 1)
        XCTAssertEqual(store.artists.first?.name, "周杰伦")

        store.toggleFavorite("pc-a")
        store.applyArtwork("https://example.com/yehuimei.jpg", toTrackPickCode: "pc-a", propagateToAlbum: true)
        XCTAssertEqual(store.track(for: "pc-b")?.artworkURL, "https://example.com/yehuimei.jpg")
        store.flush()

        // 切账号后相互隔离
        store.selectAccount("device:2002")
        XCTAssertTrue(store.tracks.isEmpty)

        // 新建实例从磁盘恢复
        let reloaded = MusicLibraryStore(directory: tempDir)
        reloaded.selectAccount("device:1001")
        XCTAssertEqual(reloaded.tracks.count, 2)
        XCTAssertTrue(reloaded.isFavorite("pc-a"))
        XCTAssertEqual(reloaded.track(for: "pc-a")?.lrcPickCode, "lrc-a")
        XCTAssertEqual(reloaded.track(for: "pc-b")?.artworkURL, "https://example.com/yehuimei.jpg")
    }

    // MARK: - 115 音乐扫描器

    @MainActor
    func testMusicCloudScannerTraversesSubfoldersAndPairsLRCFiles() async {
        let pages: [String: [P115File]] = [
            "100": [
                P115File(id: "101", parentId: "100", name: "陈奕迅 - U87", isDir: true, kind: "folder", size: 0, pickCode: "", sha1: "", updatedAt: "", thumbUrl: ""),
                P115File(id: "102", parentId: "100", name: "movie.mkv", isDir: false, kind: "video", size: 1_000_000, pickCode: "pc-vid", sha1: "", updatedAt: "", thumbUrl: ""),
            ],
            "101": [
                P115File(id: "201", parentId: "101", name: "01. 浮夸.flac", isDir: false, kind: "audio", size: 41_000_000, pickCode: "pc-fk", sha1: "", updatedAt: "", thumbUrl: ""),
                P115File(id: "202", parentId: "101", name: "01. 浮夸.lrc", isDir: false, kind: "lrc", size: 1_500, pickCode: "pc-fk-lrc", sha1: "", updatedAt: "", thumbUrl: ""),
                P115File(id: "203", parentId: "101", name: "02. 夕阳无限好.mp3", isDir: false, kind: "audio", size: 8_500_000, pickCode: "pc-xy", sha1: "", updatedAt: "", thumbUrl: ""),
            ],
        ]

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MusicScannerTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = MusicLibraryStore(directory: tempDir)
        store.selectAccount("device:scan-test")

        let scanner = MusicCloudScanner(minimumRequestInterval: 0, maximumAttempts: 1, retryBaseDelay: 0)
        let finished = expectation(description: "music scan finished")

        scanner.start(
            roots: [MusicSavedFolder(id: "100", name: "无损音乐")],
            fetchPage: { cid, _ in
                Direct115FilePage(files: pages[cid] ?? [], nextOffset: nil)
            },
            onBatch: { batch in
                store.upsert(batch)
            },
            onComplete: { _ in
                finished.fulfill()
            }
        )

        await fulfillment(of: [finished], timeout: 5)
        XCTAssertEqual(scanner.phase, .completed)
        XCTAssertEqual(store.tracks.count, 2)
        XCTAssertEqual(scanner.progress.losslessTracks, 1)
        let fukua = store.track(for: "pc-fk")
        XCTAssertEqual(fukua?.title, "浮夸")
        XCTAssertEqual(fukua?.artist, "陈奕迅")
        XCTAssertEqual(fukua?.album, "U87")
        XCTAssertEqual(fukua?.lrcPickCode, "pc-fk-lrc")
    }

    @MainActor
    func testMusicPlayerReturnsToEntryAfterNestedMenusAndInteractiveBack() {
        let navigation = HomeNavigation()
        navigation.path.append(MusicRoute.search)
        navigation.path.append(MusicRoute.collection(.album("ambient")))
        navigation.openMusicPlayer()
        navigation.openMusicPlayer()
        XCTAssertEqual(navigation.path.count, 3)
        XCTAssertTrue(navigation.showsMusicPlayer)
        navigation.path.append(MusicRoute.options)
        navigation.path.append(MusicRoute.sleepTimer)
        navigation.path.removeLast()
        XCTAssertTrue(navigation.showsMusicPlayer)
        navigation.closeMusicPlayer()
        XCTAssertFalse(navigation.showsMusicPlayer)
        XCTAssertEqual(navigation.path.count, 2)

        navigation.openMusicPlayer()
        navigation.path.removeLast()
        XCTAssertFalse(navigation.showsMusicPlayer)
        navigation.closeMusicPlayer()
        XCTAssertEqual(navigation.path.count, 2)
    }

    @MainActor
    func testClearingPlaybackHistoryKeepsSongsAndFavorites() {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = MusicLibraryStore(directory: directory)
        store.selectAccount("device:history")
        let track = MusicTrack(pickCode: "song", fileID: "7", parentID: "0", folderName: "",
                               fileName: "Rain.wav", title: "Rain", artist: "River", album: "Summer")
        store.toggleFavorite(track: track)
        store.recordRecentPlay(track.id)
        XCTAssertEqual(store.recentTracks, [track])
        store.clearRecentPlays()
        store.selectAccount("device:other")
        store.selectAccount("device:history")
        XCTAssertTrue(store.recentTracks.isEmpty)
        XCTAssertEqual(store.favoriteTracks, [track])
        XCTAssertEqual(store.tracks, [track])
    }

    @MainActor
    func testFavoritesFromCloudAndFilteredQueueScope() {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = MusicLibraryStore(directory: directory)
        store.selectAccount("device:music")
        let cloud = MusicTrack(pickCode: "from-cloud", fileID: "42", parentID: "0", folderName: "",
                               fileName: "Morning.flac", title: "Morning", artist: "River", album: "Summer")
        let other = MusicTrack(pickCode: "second", fileID: "43", parentID: "0", folderName: "",
                               fileName: "Dawn.mp3", title: "Dawn", artist: "River", album: "Summer")
        store.upsert([other])
        store.recordRecentPlay(cloud.id)
        store.toggleFavorite(track: cloud)
        XCTAssertEqual(store.favoriteTracks, [cloud])
        XCTAssertEqual(store.recentTracks, [cloud])
        XCTAssertEqual(store.filteredTracks(query: " FLAC ", sort: .defaultOrder), [cloud])
        XCTAssertEqual(store.filteredTracks(query: "River", sort: .title), [other, cloud])
        XCTAssertTrue(store.filteredTracks(query: "mp3", sort: .defaultOrder, onlyFavorites: true).isEmpty)
        store.toggleFavorite(track: cloud)
        XCTAssertTrue(store.favoriteTracks.isEmpty)
        XCTAssertEqual(store.tracks.count, 2)
        store.remove(pickCodes: [cloud.id])
        XCTAssertTrue(store.recentTracks.isEmpty)
    }

    @MainActor
    func testMusicEngineUsesExclusiveAudioAndPopulatesLockScreenMetadata() {
        let options = Dictionary(uniqueKeysWithValues: MusicPlaybackEngine.engineAudioOptions)
        XCTAssertEqual(options["vo"], "null")
        XCTAssertEqual(options["vid"], "no")
        XCTAssertEqual(options["audio-exclusive"], "yes")

        let track = MusicTrack(
            pickCode: "pc-lock",
            fileID: "99",
            parentID: "0",
            folderName: "",
            fileName: "Cornfield Chase.flac",
            title: "Cornfield Chase",
            artist: "Hans Zimmer",
            album: "Interstellar",
            duration: 126.5
        )
        let playingInfo = MusicPlaybackEngine.makeNowPlayingInfo(
            track: track,
            currentTime: 32.0,
            duration: 126.5,
            isPlaying: true,
            isBuffering: false,
            queueCount: 5,
            currentIndex: 2,
            artwork: nil
        )
        XCTAssertEqual(playingInfo[MPMediaItemPropertyTitle] as? String, "Cornfield Chase")
        XCTAssertEqual(playingInfo[MPMediaItemPropertyArtist] as? String, "Hans Zimmer")
        XCTAssertEqual(playingInfo[MPMediaItemPropertyAlbumTitle] as? String, "Interstellar")
        XCTAssertEqual(playingInfo[MPMediaItemPropertyPlaybackDuration] as? Double, 126.5)
        XCTAssertEqual(playingInfo[MPNowPlayingInfoPropertyElapsedPlaybackTime] as? Double, 32.0)
        XCTAssertEqual(playingInfo[MPNowPlayingInfoPropertyPlaybackRate] as? Double, 1.0)
        XCTAssertEqual(playingInfo[MPNowPlayingInfoPropertyDefaultPlaybackRate] as? Double, 1.0)
        XCTAssertEqual(playingInfo[MPNowPlayingInfoPropertyIsLiveStream] as? Bool, false)
        XCTAssertEqual(playingInfo[MPNowPlayingInfoPropertyMediaType] as? UInt, MPNowPlayingInfoMediaType.audio.rawValue)
        XCTAssertEqual(playingInfo[MPNowPlayingInfoPropertyPlaybackQueueCount] as? Int, 5)
        XCTAssertEqual(playingInfo[MPNowPlayingInfoPropertyPlaybackQueueIndex] as? Int, 2)

        let bufferingInfo = MusicPlaybackEngine.makeNowPlayingInfo(
            track: track,
            currentTime: 32.0,
            duration: 126.5,
            isPlaying: true,
            isBuffering: true,
            queueCount: 5,
            currentIndex: 2,
            artwork: nil
        )
        XCTAssertEqual(bufferingInfo[MPNowPlayingInfoPropertyPlaybackRate] as? Double, 0.0)
    }
}
