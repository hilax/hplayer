import XCTest

final class MusicChannelUITests: XCTestCase {
    private func launch(_ screen: String = "music", light: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["HPLAYER_DESIGN_SCREEN"] = screen
        app.launchEnvironment["HPLAYER_DESIGN_STYLE"] = light ? "light" : "dark"
        app.launch()
        XCTAssertTrue(app.buttons["home.channel.music"].waitForExistence(timeout: 25))
        return app
    }

    private func waitForButton(_ identifier: String, in app: XCUIApplication,
                               file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let button = app.buttons[identifier].firstMatch
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            button.exists && button.isHittable
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 10), .completed, identifier, file: file, line: line)
        return button
    }

    private func capture(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.lifetime = .keepAlways
        shot.name = name
        add(shot)
    }

    func testMusicChannelSearchAndCategories() {
        let app = launch(light: true)
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["home.channel.music"].isSelected)
        let search = waitForButton("music.search", in: app)
        capture("Music Library")
        search.tap()
        let query = app.textFields["music.searchField"]
        XCTAssertTrue(query.waitForExistence(timeout: 10))
        query.tap()
        query.typeText("First Step")
        _ = waitForButton("music.track.interstellar-0", in: app)
        XCTAssertFalse(app.buttons["music.track.interstellar-1"].exists)
        XCTAssertFalse(app.textFields["search.query"].exists)
        XCTAssertFalse(app.navigationBars["搜索音乐库"].exists)
        waitForButton("music.search.back", in: app).tap()
        waitForButton("music.segment.favorites", in: app).tap()
        _ = waitForButton("music.track.dune-1", in: app)
        XCTAssertFalse(app.buttons["music.track.interstellar-0"].exists)
        waitForButton("music.segment.albums", in: app).tap()
        let album = waitForButton("music.album.dir:interstellar|星际穿越", in: app)
        capture("Music Albums")
        album.tap()
        _ = waitForButton("music.track.interstellar-0", in: app)
        XCTAssertFalse(app.buttons["music.track.dune-1"].exists)
    }

    private func checkQueueSheet(_ app: XCUIApplication) {
        let current = waitForButton("music.queue.current", in: app)
        XCTAssertGreaterThan(current.frame.minY, app.frame.height * 0.2)
        XCTAssertFalse(app.navigationBars["播放列表"].exists)
    }

    private func dragQueueSheet(_ app: XCUIApplication, to fraction: CGFloat) {
        let current = waitForButton("music.queue.current", in: app)
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let grabber = origin.withOffset(CGVector(dx: app.frame.midX, dy: current.frame.minY - 12))
        grabber.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: fraction)))
    }

    private func dismissQueueSheet(_ app: XCUIApplication) {
        dragQueueSheet(app, to: 0.94)
        XCTAssertTrue(app.buttons["music.queue.current"].waitForNonExistence(timeout: 6))
    }

    func testQueueExpandsAndReordersWithoutRestartingPlayback() {
        let app = launch(light: true)
        defer { app.terminate() }
        waitForButton("music.playAll", in: app).tap()
        let toggle = waitForButton("music.player.playPause", in: app)
        let playing = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in toggle.label == "暂停" }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [playing], timeout: 12), .completed)
        toggle.tap()
        waitForButton("music.player.artwork", in: app).tap()
        waitForButton("music.lyric.1", in: app).tap()
        waitForButton("music.player.queue", in: app).tap()
        checkQueueSheet(app)
        dragQueueSheet(app, to: 0.04)
        let tab = waitForButton("music.queue.current", in: app)
        XCTAssertLessThan(tab.frame.minY, app.frame.height * 0.2)
        capture("Music Queue Expanded")

        let sort = waitForButton("music.queue.sort", in: app)
        sort.tap()
        let current = app.buttons["music.queue.track.interstellar-0"].firstMatch
        let next = app.buttons["music.queue.track.interstellar-1"].firstMatch
        XCTAssertTrue(current.waitForExistence(timeout: 5))
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        // 拖动列表最右侧的系统排序手柄，不能触发面板下滑。
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let start = origin.withOffset(CGVector(dx: app.frame.width - 29, dy: current.frame.midY))
        let end = origin.withOffset(CGVector(dx: app.frame.width - 29, dy: next.frame.maxY + 14))
        start.press(forDuration: 0.65, thenDragTo: end)
        sort.tap()
        XCTAssertTrue(current.isSelected)
        XCTAssertGreaterThan(current.frame.midY, next.frame.midY)
        current.tap()
        XCTAssertTrue(toggle.waitForExistence(timeout: 6))
        XCTAssertEqual(toggle.label, "播放")
        let progress = app.descendants(matching: .any)["music.player.progress"].firstMatch
        XCTAssertTrue((progress.value as? String)?.contains("0:30") == true)
    }

    func testPlayerAndMenusReturnToChannel() {
        let app = launch()
        defer { app.terminate() }
        waitForButton("music.playAll", in: app).tap()
        let pause = waitForButton("music.player.playPause", in: app)
        XCTAssertTrue(app.navigationBars.firstMatch.exists)
        XCTAssertTrue(app.buttons["music.player.artwork"].exists)
        XCTAssertFalse(app.sheets.firstMatch.exists)
        let playing = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in pause.label == "暂停" }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [playing], timeout: 12), .completed)
        capture("Music Player")
        pause.tap()
        waitForButton("music.player.favorite", in: app).tap()
        waitForButton("music.player.lyricsToggle", in: app).tap()
        let lyric = waitForButton("music.lyric.1", in: app)
        lyric.tap()
        XCTAssertTrue(lyric.exists)
        let progress = app.descendants(matching: .any)["music.player.progress"].firstMatch
        XCTAssertTrue((progress.value as? String)?.contains("0:30") == true)
        capture("Music Lyrics")
        waitForButton("music.player.lyricsToggle", in: app).tap()
        waitForButton("music.player.sleep", in: app).tap()
        XCTAssertTrue(app.navigationBars["定时关闭"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.sheets.firstMatch.exists)
        waitForButton("music.sleep.min-15", in: app).tap()
        waitForButton("music.player.queue", in: app).tap()
        checkQueueSheet(app)
        let next = waitForButton("music.queue.track.interstellar-1", in: app)
        capture("Music Queue")
        next.tap()
        waitForButton("music.player.more", in: app).tap()
        _ = waitForButton("music.options.stop", in: app)
        XCTAssertTrue(app.navigationBars["歌曲选项"].exists)
        waitForButton("music.options.queue", in: app).tap()
        checkQueueSheet(app)
        dismissQueueSheet(app)
        XCTAssertTrue(app.navigationBars["歌曲选项"].exists)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        _ = waitForButton("music.player.playPause", in: app)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let open = waitForButton("music.miniPlayer.open", in: app)
        XCTAssertTrue(app.buttons["home.channel.music"].isSelected)
        capture("Music Mini Player")
        open.tap()
        waitForButton("music.player.queue", in: app).tap()
        waitForButton("music.queue.clear", in: app).tap()
        app.alerts.buttons["清空"].tap()
        _ = waitForButton("music.playAll", in: app)
        XCTAssertFalse(app.buttons["music.miniPlayer.open"].exists)
    }

    func testDevicesPushAndQueueSheetPreservesPlaybackHistory() {
        let app = launch(light: true)
        defer { app.terminate() }
        waitForButton("music.playAll", in: app).tap()
        waitForButton("music.player.devices", in: app).tap()
        _ = waitForButton("music.devices.timer", in: app)
        XCTAssertTrue(app.navigationBars["播放设备"].exists)
        XCTAssertFalse(app.sheets.firstMatch.exists)
        capture("Music Devices")
        waitForButton("music.devices.timer", in: app).tap()
        XCTAssertTrue(app.navigationBars["定时关闭"].waitForExistence(timeout: 6))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        _ = waitForButton("music.devices.quality", in: app)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        waitForButton("music.player.queue", in: app).tap()
        checkQueueSheet(app)
        let sort = waitForButton("music.queue.sort", in: app)
        capture("Music Current")
        sort.tap()
        XCTAssertFalse(app.buttons["music.queue.remove.interstellar-1"].exists)
        sort.tap()
        waitForButton("music.queue.remove.interstellar-1", in: app).tap()
        XCTAssertFalse(app.buttons["music.queue.track.interstellar-1"].exists)
        waitForButton("music.queue.history", in: app).tap()
        let removed = waitForButton("music.history.track.interstellar-1", in: app)
        capture("Music History")
        removed.tap()
        waitForButton("music.player.queue", in: app).tap()
        XCTAssertTrue(waitForButton("music.queue.track.interstellar-1", in: app).isSelected)
        waitForButton("music.queue.history", in: app).tap()
        waitForButton("music.history.clear", in: app).tap()
        app.alerts.buttons["清空"].tap()
        XCTAssertTrue(app.staticTexts["暂无播放历史"].waitForExistence(timeout: 6))
        waitForButton("music.queue.current", in: app).tap()
        _ = waitForButton("music.queue.track.interstellar-1", in: app)
        dismissQueueSheet(app)
        _ = waitForButton("music.player.playPause", in: app)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        _ = waitForButton("music.miniPlayer.open", in: app)
        capture("Music Return Light")
    }

    func testMusicLivesOnHomeWithoutDuplicateEntrances() {
        let app = launch("music-empty")
        defer { app.terminate() }
        waitForButton("home.channel.music", in: app).tap()
        _ = waitForButton("music.empty.pickFolders", in: app)
        _ = waitForButton("music.empty.scanAll", in: app)
        app.tabBars.buttons["网盘"].tap()
        _ = waitForButton("cloud.offline", in: app)
        XCTAssertFalse(app.buttons["cloud.music"].exists)
        app.tabBars.buttons["我的"].tap()
        _ = waitForButton("mine.local", in: app)
        XCTAssertFalse(app.buttons["mine.music"].exists)
        XCTAssertFalse(app.staticTexts["115 无损音乐"].exists)
        app.tabBars.buttons["网盘"].tap()
        waitForButton("library.file.audio", in: app).tap()
        waitForButton("music.player.favorite", in: app).tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        _ = waitForButton("library.file.audio", in: app)
        app.tabBars.buttons["首页"].tap()
        waitForButton("music.segment.favorites", in: app).tap()
        _ = waitForButton("music.track.preview-audio", in: app)
    }
}
