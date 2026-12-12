import XCTest

final class PlaybackUITests: XCTestCase {
    func testAutomaticHDRInBothOrientations() {
        continueAfterFailure = false
        let app = XCUIApplication()
        // 合成的 10 位 HEVC 灰阶，BT.2020 / PQ，峰值 1000 尼特。
        app.launchEnvironment["HPLAYER_UI_TEST_URL"] = "http://127.0.0.1:8765/range/hdr-pq-fixture.mp4"
        app.launchEnvironment["HPLAYER_UI_TEST_115_HEADERS"] = "1"
        app.launchEnvironment["HPLAYER_UI_TEST_115_COOKIE"] = "UID=ui-test; CID=ui-test; SEID=ui-test; KID=ui-test"
        app.launchEnvironment["HPLAYER_UI_TEST_KEEP_CONTROLS_VISIBLE"] = "1"
        app.launch()
        let surface = app.otherElements["playback.surface"]
        let pause = app.buttons["playback.playPause"]
        let more = app.buttons["playback.more"]
        let toggle = app.switches["playback.autoHDR"].firstMatch
        XCTAssertTrue(wait(timeout: 30) {
            surface.exists && self.isLandscape(app) && self.metric("time", surface: surface) > 1
                && (pause.value as? String) == "playing"
        }, "HDR fixture did not start: \(surface.value as? String ?? "")")
        more.tap()
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        let wasOn = (toggle.value as? String) == "1"
        let change = {
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        }
        if wasOn { change() }
        XCTAssertTrue(wait { (toggle.value as? String) == "0" })
        // 只有 mpv 实际报告 SDR 输出才显示这个标签。模拟器不要求支持 EDR。
        XCTAssertTrue(app.staticTexts["HDR → SDR"].waitForExistence(timeout: 8))
        snapshot("HDR-landscape-SDR")
        surface.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5)).tap()
        XCTAssertTrue(wait { !toggle.exists })
        pause.tap()
        XCTAssertTrue(wait { (pause.value as? String) == "paused" })
        let position = metric("time", surface: surface)
        app.buttons["playback.orientation"].tap()
        XCTAssertTrue(wait { !self.isLandscape(app) && more.isHittable })
        more.tap()
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "0")
        change()
        XCTAssertTrue(wait { (toggle.value as? String) == "1" })
        snapshot("HDR-portrait-auto")
        XCTAssertEqual(pause.value as? String, "paused")
        XCTAssertEqual(metric("time", surface: surface), position, accuracy: 0.3)
        if !wasOn { change() }
    }

    func testScreenSeekingKeepsControlsHiddenInLandscape() {
        checkScreenSeekingKeepsControlsHidden(portrait: false)
    }

    func testScreenSeekingKeepsControlsHiddenInPortrait() {
        checkScreenSeekingKeepsControlsHidden(portrait: true)
    }

    func testLandscapeTapAndSeekCanFollowEachOther() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["HPLAYER_UI_TEST_URL"] = "http://127.0.0.1:8765/range/seek-fixture.mp4"
        app.launchEnvironment["HPLAYER_UI_TEST_115_HEADERS"] = "1"
        app.launchEnvironment["HPLAYER_UI_TEST_115_COOKIE"] = "UID=ui-test; CID=ui-test; SEID=ui-test; KID=ui-test"
        app.launchEnvironment["HPLAYER_UI_TEST_KEEP_CONTROLS_VISIBLE"] = "1"
        app.launch()

        let surface = app.otherElements["playback.surface"]
        let playPause = app.buttons["playback.playPause"]
        XCTAssertTrue(wait(timeout: 30) {
            surface.exists && self.isLandscape(app) && (playPause.value as? String) == "playing"
                && self.metric("time", surface: surface) > 1 && app.sliders.firstMatch.isEnabled
        }, "Landscape playback must be ready to seek")

        let center = surface.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.42))
        let before = metric("time", surface: surface)
        // Send the inputs in order without polling for a UI change between gestures.
        center.tap()
        swipe(surface, from: CGVector(dx: 0.5, dy: 0.42), to: CGVector(dx: 0.8, dy: 0.46))
        center.doubleTap()
        XCTAssertTrue(wait {
            (surface.value as? String)?.hasPrefix("快进 + ") == true
                && self.metric("time", surface: surface) > before + 5
        }, "A swipe following a tap must seek forward")
        assertControlsStayHidden(in: app)
        revealPlaybackControls(in: app, surface: surface)
        XCTAssertTrue(wait { (playPause.value as? String) == "paused" }, "A double tap after seeking must pause")

        center.tap()
        XCTAssertTrue(wait { !playPause.exists }, "Start the reverse sequence with controls hidden")
        let afterForward = metric("time", surface: surface)
        swipe(surface, from: CGVector(dx: 0.8, dy: 0.46), to: CGVector(dx: 0.45, dy: 0.42))
        center.doubleTap()
        XCTAssertTrue(wait {
            (surface.value as? String)?.hasPrefix("快退 - ") == true
                && self.metric("time", surface: surface) < afterForward - 5
        }, "A left swipe must seek backward")
        assertControlsStayHidden(in: app)
        revealPlaybackControls(in: app, surface: surface)
        XCTAssertTrue(wait { (playPause.value as? String) == "playing" }, "A double tap after seeking must resume")
    }

    private func checkScreenSeekingKeepsControlsHidden(portrait: Bool) {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["HPLAYER_UI_TEST_URL"] = "http://127.0.0.1:8765/range/seek-fixture.mp4"
        app.launchEnvironment["HPLAYER_UI_TEST_115_HEADERS"] = "1"
        app.launchEnvironment["HPLAYER_UI_TEST_115_COOKIE"] = "UID=ui-test; CID=ui-test; SEID=ui-test; KID=ui-test"
        // Automatic hiding must not make this pass: the swipe itself must hide the controls.
        app.launchEnvironment["HPLAYER_UI_TEST_KEEP_CONTROLS_VISIBLE"] = "1"
        app.launch()

        let surface = app.otherElements["playback.surface"]
        let pause = app.buttons["playback.playPause"]
        let slider = app.sliders.firstMatch
        XCTAssertTrue(wait(timeout: 30) {
            surface.exists && (pause.value as? String) == "playing"
                && self.metric("time", surface: surface) > 1 && slider.isEnabled
        }, "The video must be playing before checking screen gestures; status=\(surface.value as? String ?? "")")
        if portrait {
            app.buttons["playback.orientation"].tap()
            XCTAssertTrue(wait { !self.isLandscape(app) })
        }
        pause.tap()
        XCTAssertTrue(wait { (pause.value as? String) == "paused" })

        swipe(surface, from: CGVector(dx: 0.2, dy: 0.6), to: CGVector(dx: 0.2, dy: 0.35))
        let levelHUD = app.descendants(matching: .any)["playback.levelHUD"]
        XCTAssertTrue(levelHUD.exists, "Brightness should show its top HUD")
        // SwiftUI reports the glyphs' accessibility bounds inside the 44pt capsule.
        // Its vertical center matches the capsule, whose top is 22pt above it.
        let levelTop = levelHUD.frame.midY - 22
        let levelShot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        levelShot.name = portrait ? "Brightness-HUD-portrait" : "Brightness-HUD-landscape"
        levelShot.lifetime = .keepAlways
        add(levelShot)
        assertControlsStayHidden(in: app)

        // Repeat while already hidden: finishing the adjustment must not reveal controls.
        swipe(surface, from: CGVector(dx: 0.2, dy: 0.35), to: CGVector(dx: 0.2, dy: 0.6))
        XCTAssertTrue((surface.value as? String ?? "").contains("亮度"))
        assertControlsStayHidden(in: app)

        revealPlaybackControls(in: app, surface: surface)
        XCTAssertEqual(pause.value as? String, "paused", "Adjusting brightness preserves pause")

        swipe(surface, from: CGVector(dx: 0.8, dy: 0.6), to: CGVector(dx: 0.8, dy: 0.35))
        XCTAssertTrue(levelHUD.exists, "Volume should show its top HUD")
        let volumeFrame = levelHUD.frame
        XCTAssertEqual(volumeFrame.midY - 22, levelTop, accuracy: 3, "Brightness and volume share the fixed top position")
        XCTAssertEqual(volumeFrame.midX, surface.frame.midX, accuracy: 3)
        let volumeShot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        volumeShot.name = portrait ? "Volume-HUD-portrait" : "Volume-HUD-landscape"
        volumeShot.lifetime = .keepAlways
        add(volumeShot)
        assertControlsStayHidden(in: app)
        swipe(surface, from: CGVector(dx: 0.8, dy: 0.35), to: CGVector(dx: 0.8, dy: 0.6))
        XCTAssertTrue((surface.value as? String ?? "").contains("音量"))
        assertControlsStayHidden(in: app)
        let before = metric("time", surface: surface)
        swipe(surface, from: CGVector(dx: 0.35, dy: 0.4), to: CGVector(dx: 0.65, dy: 0.4))
        let seekHUD = app.descendants(matching: .any)["playback.seekHUD"]
        XCTAssertTrue(seekHUD.exists, "Seeking should show the target time")
        let seekFrame = seekHUD.frame
        let seekShot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        seekShot.name = portrait ? "Seek-HUD-portrait" : "Seek-HUD-landscape"
        seekShot.lifetime = .keepAlways
        add(seekShot)
        XCTAssertEqual(seekFrame.minY, levelTop, accuracy: 3, "Seek and brightness HUDs share the same height")
        XCTAssertEqual(seekFrame.midX, surface.frame.midX, accuracy: 3, "The seek HUD stays horizontally centered")
        XCTAssertLessThan(seekFrame.maxY, surface.frame.midY, "Seek feedback must leave the middle of the video clear")
        XCTAssertTrue(wait { self.metric("time", surface: surface) > before + 5 }, "Right swipe must seek forward")
        assertControlsStayHidden(in: app)

        let afterForward = metric("time", surface: surface)
        swipe(surface, from: CGVector(dx: 0.65, dy: 0.4), to: CGVector(dx: 0.4, dy: 0.4))
        XCTAssertTrue(wait { self.metric("time", surface: surface) < afterForward - 5 }, "Left swipe must seek backward")
        assertControlsStayHidden(in: app)

        revealPlaybackControls(in: app, surface: surface)
        XCTAssertEqual(pause.value as? String, "paused", "Screen seeking must preserve the paused state")

        // Dragging the visible timeline is a separate gesture and should keep its controls visible.
        let beforeTimeline = metric("time", surface: surface)
        // This fixture is 120 seconds long. Start on the actual thumb: UISlider
        // doesn't begin tracking a drag that starts on an unrelated part of the track.
        slider.coordinate(withNormalizedOffset: CGVector(dx: beforeTimeline / 120, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: slider.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.5)))
        XCTAssertTrue(wait { self.metric("time", surface: surface) > beforeTimeline + 5 },
                      "Dragging the thumb must seek; status=\(surface.value as? String ?? "")")
        XCTAssertTrue(pause.exists && slider.exists, "Dragging the timeline must keep its controls visible")
    }

    private func assertControlsStayHidden(in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let controlIDs = ["playback.close", "playback.playPause", "playback.previous", "playback.next",
                          "playback.more", "playback.screenshot", "playback.lock", "playback.unlock", "playback.orientation"]
        let buttons = app.buttons.matching(NSPredicate(format: "identifier IN %@", controlIDs))
        let controlsVisible = { buttons.firstMatch.exists || app.sliders.firstMatch.exists }
        XCTAssertTrue(wait(timeout: 3) { !controlsVisible() }, "Screen gestures must hide buttons and the timeline", file: file, line: line)
        let reappeared = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in controlsVisible() }, object: nil)
        reappeared.isInverted = true
        XCTAssertEqual(XCTWaiter.wait(for: [reappeared], timeout: 1.5), .completed,
                       "Finishing a screen gesture must not bring the controls back", file: file, line: line)
    }

    private func revealPlaybackControls(in app: XCUIApplication, surface: XCUIElement) {
        if !app.buttons["playback.playPause"].exists {
            surface.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap()
        }
        XCTAssertTrue(app.buttons["playback.playPause"].waitForExistence(timeout: 3), "A single tap should reveal the controls")
    }

    func testCloseRestoresPortraitAndAllowsReopening() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["HPLAYER_UI_TEST_URL"] = "http://127.0.0.1:8765/hls-fixture/index.m3u8"
        app.launchEnvironment["HPLAYER_UI_TEST_KEEP_CONTROLS_VISIBLE"] = "1"
        app.launch()

        let close = app.buttons["playback.close"]
        let reopen = app.buttons["playbackTest.reopen"]
        let previousPage = app.staticTexts["playbackTest.previousPage"]
        let orientation = app.buttons["playback.orientation"]
        let surface = app.otherElements["playback.surface"]
        XCTAssertTrue(wait { close.exists && surface.exists && orientation.exists && orientation.label == "竖屏" },
                      "Player should open in landscape; debug=\(debugText(app)); window=\(surface.frame)")
        XCTAssertTrue(wait { self.isLandscape(app) }, "The player window should be in real landscape")
        close.tap()
        XCTAssertTrue(wait { !surface.exists && previousPage.exists && reopen.isHittable && self.isPortraitWindow(app) },
                      "Closing must simply reveal the previous page, which was portrait all along")

        reopen.tap()
        XCTAssertTrue(wait { close.exists && surface.exists && orientation.exists && orientation.label == "竖屏" },
                      "The player should reopen in landscape")
        orientation.tap()
        XCTAssertTrue(wait { orientation.label == "横屏" && !self.isLandscape(app) && surface.frame.height < app.windows.firstMatch.frame.height * 0.5 },
                      "Player should switch to the portrait layout before the second close")
        close.tap()
        XCTAssertTrue(wait { !surface.exists && previousPage.exists && reopen.isHittable && self.isPortraitWindow(app) },
                      "Closing a portrait player should also restore an interactive previous page")
    }

    func testPlaybackControlsAndLandscape() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["HPLAYER_UI_TEST_URL"] = "http://127.0.0.1:8765/hls-fixture/index.m3u8"
        app.launchEnvironment["HPLAYER_UI_TEST_115_HEADERS"] = "1"
        app.launchEnvironment["HPLAYER_UI_TEST_115_COOKIE"] = "UID=ui-test; CID=ui-test; SEID=ui-test; KID=ui-test"
        app.launchEnvironment["HPLAYER_UI_TEST_KEEP_CONTROLS_VISIBLE"] = "1"
        app.launch()
        addTeardownBlock {
            if self.testRun?.hasSucceeded == false {
                let hierarchy = XCTAttachment(string: app.debugDescription)
                hierarchy.lifetime = .keepAlways
                self.add(hierarchy)
                let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
                screenshot.lifetime = .keepAlways
                self.add(screenshot)
            }
        }

        let surface = app.otherElements["playback.surface"]
        let orientation = app.buttons["playback.orientation"]
        let pause = app.buttons["playback.playPause"]
        let elapsed = app.staticTexts["playback.elapsed"]
        XCTAssertTrue(wait { surface.exists && orientation.exists && orientation.label == "竖屏" }, "Player should open in landscape; debug=\(debugText(app)); window=\(surface.frame)")
        XCTAssertFalse(app.alerts.firstMatch.exists)
        XCTAssertTrue(wait { self.isLandscape(app) }, "The player window should be in real landscape")
        let frame = surface.frame
        XCTAssertGreaterThan(pause.frame.midY, frame.height * 0.72, "Landscape transport belongs below the timeline")
        XCTAssertEqual(pause.frame.midX, frame.midX, accuracy: frame.width * 0.03, "Landscape transport sits in the middle, under the timeline")
        XCTAssertLessThan(app.buttons["playback.previous"].frame.midX, pause.frame.midX, "Previous is left of play/pause")
        XCTAssertGreaterThan(app.buttons["playback.next"].frame.midX, pause.frame.midX, "Next is right of play/pause")
        // 画质、倍速在左，字幕、选集在右；时间贴着进度条两端
        let slider = app.sliders.firstMatch
        XCTAssertLessThan(app.buttons["playback.quality"].frame.midX, app.buttons["playback.speed"].frame.midX)
        XCTAssertLessThan(app.buttons["playback.speed"].frame.midX, pause.frame.midX, "Quality and speed sit left of the transport")
        XCTAssertGreaterThan(app.buttons["playback.subtitles"].frame.midX, pause.frame.midX, "Subtitles sit right of the transport")
        XCTAssertGreaterThan(app.buttons["playback.playlist"].frame.midX, app.buttons["playback.subtitles"].frame.midX)
        XCTAssertLessThanOrEqual(elapsed.frame.maxX, slider.frame.minX + 4, "Elapsed time sits left of the timeline")
        XCTAssertGreaterThanOrEqual(app.staticTexts["总时长"].frame.minX, slider.frame.maxX - 4, "Total time sits right of the timeline")
        XCTAssertLessThan(slider.frame.minX - elapsed.frame.maxX, 14, "Elapsed time hugs the timeline")
        XCTAssertLessThan(app.staticTexts["总时长"].frame.minX - slider.frame.maxX, 14, "Total time hugs the timeline")
        XCTAssertLessThan(abs(elapsed.frame.midY - slider.frame.midY), 12, "Elapsed time is on the timeline row")
        let lockButton = app.buttons["playback.lock"]
        let screenshotButton = app.buttons["playback.screenshot"]
        XCTAssertGreaterThan(lockButton.frame.midX, frame.width * 0.5, "Lock control sits on the right side in landscape")
        XCTAssertLessThan(lockButton.frame.midX, frame.width * 0.91, "Lock control should sit inward from the right edge")
        XCTAssertGreaterThan(screenshotButton.frame.midX, frame.width * 0.5, "Screenshot control sits in the top-right bar")
        XCTAssertLessThan(screenshotButton.frame.midY, frame.height * 0.35, "Screenshot control belongs to the landscape top bar")
        XCTAssertTrue(wait { (pause.value as? String) == "playing" && self.seconds(elapsed.label) > 0 && app.sliders.firstMatch.isEnabled }, "HLS should play with working seeking")

        pause.tap()
        XCTAssertTrue(wait { (pause.value as? String) == "paused" })
        // 倍速点开是一条玻璃分段条，停在进度条上方；选一档后自己收起、倍速生效
        app.buttons["playback.speed"].tap()
        let fast = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "1.5×")).firstMatch
        XCTAssertTrue(fast.waitForExistence(timeout: 5), "Speed options open beside the button")
        XCTAssertLessThan(fast.frame.width, 130, "Each speed is a compact segment, not a fixed-width panel")
        snapshot("Popover-speed")
        XCTAssertLessThanOrEqual(fast.frame.maxY, slider.frame.minY + 4, "The speed bar sits above the timeline")
        fast.tap()
        XCTAssertTrue(wait { (surface.value as? String)?.contains("rate=1.5") == true }, "Picking a speed applies it")
        XCTAssertTrue(wait { !fast.exists }, "The speed bar closes after picking")
        app.buttons["playback.speed"].tap()
        let normal = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "1.0×")).firstMatch
        XCTAssertTrue(normal.waitForExistence(timeout: 5))
        normal.tap()
        XCTAssertTrue(wait { (surface.value as? String)?.contains("rate=1;") == true }, "Back to normal speed")
        XCTAssertTrue(wait { !normal.exists }, "The speed bar closes by itself before the gestures below")
        let before = seconds(elapsed.label)
        swipe(surface, from: CGVector(dx: 0.4, dy: 0.32), to: CGVector(dx: 0.65, dy: 0.32))
        XCTAssertTrue(wait { (surface.value as? String)?.contains("快进") == true })
        XCTAssertTrue(wait { self.metric("time", surface: surface) > before + 2 }, "Right swipe must advance playback time")
        revealPlaybackControls(in: app, surface: surface)
        XCTAssertTrue(wait { self.metric("time", surface: surface) > before + 2 && (pause.value as? String) == "paused" }, "Decoder should seek while preserving pause")
        let afterForward = metric("time", surface: surface)
        swipe(surface, from: CGVector(dx: 0.65, dy: 0.32), to: CGVector(dx: 0.4, dy: 0.32))
        XCTAssertTrue(wait { (surface.value as? String)?.contains("快退") == true })
        XCTAssertTrue(wait { self.metric("time", surface: surface) < afterForward - 2 }, "Left swipe must rewind playback time")
        revealPlaybackControls(in: app, surface: surface)
        XCTAssertTrue(wait { self.metric("time", surface: surface) < afterForward - 2 && (pause.value as? String) == "paused" })

        swipe(surface, from: CGVector(dx: 0.2, dy: 0.4), to: CGVector(dx: 0.2, dy: 0.65))
        XCTAssertTrue(wait { (surface.value as? String)?.contains("亮度") == true })
        let dimmed = metric("brightness", surface: surface)
        swipe(surface, from: CGVector(dx: 0.2, dy: 0.65), to: CGVector(dx: 0.2, dy: 0.4))
        XCTAssertTrue(wait { self.metric("brightness", surface: surface) > dimmed + 0.1 }, "Left vertical swipe must change brightness")

        swipe(surface, from: CGVector(dx: 0.8, dy: 0.4), to: CGVector(dx: 0.8, dy: 0.65))
        XCTAssertTrue(wait { (surface.value as? String)?.contains("音量") == true })
        let quieter = metric("volume", surface: surface)
        swipe(surface, from: CGVector(dx: 0.8, dy: 0.65), to: CGVector(dx: 0.8, dy: 0.4))
        XCTAssertTrue(wait { self.metric("volume", surface: surface) > quieter + 0.1 }, "Right vertical swipe must change volume")

        let center = surface.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.28))
        center.doubleTap()
        assertControlsStayHidden(in: app)
        revealPlaybackControls(in: app, surface: surface)
        XCTAssertTrue(wait { (pause.value as? String) == "playing" }, "Double tap should resume")
        center.press(forDuration: 1.2)
        XCTAssertTrue(wait { (surface.value as? String)?.contains("长按 ") == true })
        XCTAssertEqual(metric("rate", surface: surface), 1, accuracy: 0.01, "Releasing long press restores normal speed")
        assertControlsStayHidden(in: app)
        revealPlaybackControls(in: app, surface: surface)
        XCTAssertTrue(wait { (pause.value as? String) == "playing" })
        center.doubleTap()
        assertControlsStayHidden(in: app)
        revealPlaybackControls(in: app, surface: surface)
        XCTAssertTrue(wait { (pause.value as? String) == "paused" }, "Double tap should pause")

        center.tap()
        XCTAssertTrue(wait { !pause.exists }, "Tap should hide controls")
        center.tap()
        XCTAssertTrue(pause.waitForExistence(timeout: 3), "Tap should reveal controls")
        app.buttons["playback.lock"].tap()
        XCTAssertTrue(app.buttons["playback.unlock"].waitForExistence(timeout: 3))
        swipe(surface, from: CGVector(dx: 0.4, dy: 0.32), to: CGVector(dx: 0.65, dy: 0.32))
        XCTAssertFalse(pause.exists, "Locked player hides playback buttons")
        center.tap()
        XCTAssertTrue(app.buttons["playback.unlock"].waitForExistence(timeout: 3), "A tap after seeking should reveal the unlock button")
        app.buttons["playback.unlock"].tap()
        XCTAssertTrue(pause.waitForExistence(timeout: 3))

        // 字幕与音轨：字幕、音轨、样式三栏，停在进度条上方；点样式会打勾，点空白处收起
        app.buttons["playback.subtitles"].tap()
        let largeSubtitles = app.buttons["字幕样式：大字"]
        XCTAssertTrue(largeSubtitles.waitForExistence(timeout: 5), "Subtitles open with a style column")
        XCTAssertTrue(app.staticTexts["音轨"].exists)
        XCTAssertLessThanOrEqual(largeSubtitles.frame.maxY, slider.frame.minY + 4, "The tracks panel sits above the timeline")
        snapshot("Popover-tracks")
        largeSubtitles.tap()
        XCTAssertTrue(wait { largeSubtitles.isSelected }, "Picking a subtitle style marks it")
        let outlineSubtitles = app.buttons["字幕样式：描边"]
        outlineSubtitles.tap()
        XCTAssertTrue(wait { outlineSubtitles.isSelected }, "Back to the default style")
        surface.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.25)).tap()
        XCTAssertTrue(wait { !largeSubtitles.exists }, "Tapping outside closes the panel")

        // 更多：解码、提前缓存、定时关闭可以点进二级页再返回
        app.buttons["playback.more"].tap()
        let sleepRow = app.buttons["playback.more.sleep"]
        XCTAssertTrue(sleepRow.waitForExistence(timeout: 5), "More opens as a menu under its button")
        snapshot("Popover-more")
        sleepRow.tap()
        XCTAssertTrue(app.buttons["本集结束"].waitForExistence(timeout: 3), "Sleep timer opens as a submenu")
        snapshot("Popover-more-sleep")
        app.buttons["返回"].tap()
        XCTAssertTrue(sleepRow.waitForExistence(timeout: 3), "Back returns to the main menu")
        surface.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5)).tap()
        XCTAssertTrue(wait { !sleepRow.exists })

        // 画面比例从顶栏按钮下面长出来
        app.buttons["playback.aspect"].tap()
        let fillAspect = app.buttons["铺满裁切"]
        XCTAssertTrue(fillAspect.waitForExistence(timeout: 5), "Aspect options drop down from the top bar")
        snapshot("Popover-aspect")
        surface.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5)).tap()
        XCTAssertTrue(wait { !fillAspect.exists })

        // 画质从 HD 图标长出来；测试视频不是 115 文件，只有原画
        app.buttons["playback.quality"].tap()
        let original = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "原画")).firstMatch
        XCTAssertTrue(original.waitForExistence(timeout: 5), "Quality opens above the HD icon")
        XCTAssertLessThanOrEqual(original.frame.maxY, slider.frame.minY + 4)
        snapshot("Popover-quality")
        // 画质面板在左下，点右边的空白处收起
        surface.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.3)).tap()
        XCTAssertTrue(wait { !original.exists }, "Tapping outside closes the quality menu")

        // 选集是右侧的玻璃面板
        app.buttons["playback.playlist"].tap()
        let next = app.buttons["playback.item.direct|测试下一集|http://127.0.0.1:8765/hls-fixture/index.m3u8"]
        XCTAssertTrue(next.waitForExistence(timeout: 3))
        snapshot("Popover-episodes")
        next.tap()
        XCTAssertTrue(app.staticTexts["测试下一集"].waitForExistence(timeout: 5))
        XCTAssertTrue(wait { (pause.value as? String) == "playing" })
        orientation.tap()
        XCTAssertTrue(wait { orientation.label == "横屏" && !self.isLandscape(app) && surface.frame.height < app.windows.firstMatch.frame.height * 0.5 })
        orientation.tap()
        XCTAssertTrue(wait { orientation.label == "竖屏" && self.isLandscape(app) })
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = "HPlayer landscape gestures"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    /// 模拟 CDN 卡死：测试服务器对第一次往文件后半段跳转的请求只接受连接、不回数据。
    /// 以前会一直「正在缓冲」，只能退出重进；现在播放器要自己发现、重连，
    /// 并从跳转的目标位置接着播。
    func testPlaybackRecoversWhenSeekStalls() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["HPLAYER_UI_TEST_URL"] = "http://127.0.0.1:8765/stall/seek-fixture.mp4"
        app.launchEnvironment["HPLAYER_UI_TEST_115_HEADERS"] = "1"
        app.launchEnvironment["HPLAYER_UI_TEST_KEEP_CONTROLS_VISIBLE"] = "1"
        // 预读调小，跳转时一定会发出新的网络请求
        app.launchEnvironment["HPLAYER_UI_TEST_PREFETCH_KB"] = "256"
        app.launch()
        addTeardownBlock {
            if self.testRun?.hasSucceeded == false {
                let hierarchy = XCTAttachment(string: app.debugDescription)
                hierarchy.lifetime = .keepAlways
                self.add(hierarchy)
                let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
                screenshot.lifetime = .keepAlways
                self.add(screenshot)
            }
        }

        let surface = app.otherElements["playback.surface"]
        let pause = app.buttons["playback.playPause"]
        XCTAssertTrue(wait {
            surface.exists && (pause.value as? String) == "playing"
                && self.metric("time", surface: surface) > 1 && app.sliders.firstMatch.isEnabled
        }, "MP4 should start playing; status=\(surface.value as? String ?? "")")

        let before = metric("time", surface: surface)
        swipe(surface, from: CGVector(dx: 0.15, dy: 0.5), to: CGVector(dx: 0.85, dy: 0.5))
        XCTAssertTrue(wait { (surface.value as? String)?.contains("快进") == true })

        // 跳转用的请求被挂住了：播放器应自动重连，从目标位置继续播放
        XCTAssertTrue(wait(timeout: 45) { self.metric("time", surface: surface) > before + 40 },
                      "Player should reconnect by itself and continue from the seek target; before=\(before) status=\(surface.value as? String ?? "")")
        let resumed = metric("time", surface: surface)
        XCTAssertTrue(wait(timeout: 15) { self.metric("time", surface: surface) > resumed + 2 },
                      "Playback should keep advancing after reconnecting; status=\(surface.value as? String ?? "")")
        revealPlaybackControls(in: app, surface: surface)
        XCTAssertEqual(pause.value as? String, "playing")

        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = "HPlayer recovered after stalled seek"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    /// 模拟快速跳转时旧位置的结束事件晚到：不能切到下一集，真正播完后仍要自动连播。
    func testStaleEOFDuringSeekDoesNotAutoAdvance() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["HPLAYER_UI_TEST_URL"] = "http://127.0.0.1:8765/range/seek-fixture.mkv"
        app.launchEnvironment["HPLAYER_UI_TEST_115_HEADERS"] = "1"
        app.launchEnvironment["HPLAYER_UI_TEST_115_COOKIE"] = "UID=ui-test; CID=ui-test; SEID=ui-test; KID=ui-test"
        app.launchEnvironment["HPLAYER_UI_TEST_KEEP_CONTROLS_VISIBLE"] = "1"
        app.launchEnvironment["HPLAYER_UI_TEST_PREFETCH_KB"] = "256"
        app.launchEnvironment["HPLAYER_UI_TEST_STALE_EOF_ON_SEEK"] = "1"
        app.launchEnvironment["HPLAYER_UI_TEST_AUTO_NEXT"] = "1"
        app.launch()

        let surface = app.otherElements["playback.surface"]
        let pause = app.buttons["playback.playPause"]
        let slider = app.sliders.firstMatch
        XCTAssertTrue(wait(timeout: 40) {
            surface.exists && (pause.value as? String) == "playing"
                && self.metric("time", surface: surface) > 1 && slider.isEnabled
        }, "The first video should start")
        let before = metric("time", surface: surface)
        swipe(surface, from: CGVector(dx: 0.12, dy: 0.42), to: CGVector(dx: 0.82, dy: 0.42))
        revealPlaybackControls(in: app, surface: surface)
        XCTAssertTrue(wait(timeout: 30) {
            let time = self.metric("time", surface: surface)
            return time > before + 80 && time < 280 && app.staticTexts["测试影片"].exists
        }, "A stale EOF must not advance to the next video; status=\(surface.value as? String ?? "")")
        let landed = metric("time", surface: surface)
        XCTAssertTrue(wait(timeout: 15) { self.metric("time", surface: surface) > landed + 2 })
        XCTAssertFalse(app.staticTexts["测试下一集"].exists)

        // The player content is rotated inside a portrait window. XCUITest's
        // normalized slider adjustment does not reliably issue a seek there,
        // so use the same on-screen gesture as the real playback regression.
        swipe(surface, from: CGVector(dx: 0.06, dy: 0.42), to: CGVector(dx: 0.94, dy: 0.42))
        swipe(surface, from: CGVector(dx: 0.06, dy: 0.42), to: CGVector(dx: 0.94, dy: 0.42))
        revealPlaybackControls(in: app, surface: surface)
        XCTAssertTrue(wait(timeout: 30) {
            app.staticTexts["测试下一集"].exists || self.metric("time", surface: surface) > 290
        }, "Playback should reach the end after seeking; status=\(surface.value as? String ?? "")")
        XCTAssertTrue(wait(timeout: 30) { app.staticTexts["测试下一集"].exists },
                      "Normal playback at the end should still advance to the next video; status=\(surface.value as? String ?? "")")
    }

    /// The fixture is an actual 3840×2160 H.264/AAC video, served with delayed Range responses.
    func testLongPress4KRestoresSelectedRateAndKeepsPlaying() throws {
        try checkLongPressKeepsControlsHidden(portrait: false)
    }

    func testLongPress4KKeepsControlsHiddenInPortrait() throws {
        try checkLongPressKeepsControlsHidden(portrait: true)
    }

    private func checkLongPressKeepsControlsHidden(portrait: Bool) throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["HPLAYER_UI_TEST_URL"] = "http://127.0.0.1:8765/range/seek-4k-fixture.mp4"
        app.launchEnvironment["HPLAYER_UI_TEST_115_HEADERS"] = "1"
        app.launchEnvironment["HPLAYER_UI_TEST_115_COOKIE"] = "UID=ui-test; CID=ui-test; SEID=ui-test; KID=ui-test"
        app.launchEnvironment["HPLAYER_UI_TEST_KEEP_CONTROLS_VISIBLE"] = "1"
        app.launch()
        let surface = app.otherElements["playback.surface"]
        let pause = app.buttons["playback.playPause"]
        XCTAssertTrue(wait(timeout: 60) {
            surface.exists && (pause.value as? String) == "playing" && app.staticTexts["4K"].exists
                && self.metric("time", surface: surface) > 1 && self.metric("buffering", surface: surface) == 0
        }, "The actual 4K video must be playing before the long press")
        app.buttons["playback.speed"].tap()
        let selectedRate = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "1.5×")).firstMatch
        XCTAssertTrue(selectedRate.waitForExistence(timeout: 5))
        snapshot("Boost-speed-selection")
        selectedRate.tap()
        XCTAssertTrue(wait { self.metric("rate", surface: surface) == 1.5 },
                      "The selected rate must apply before testing the hold; status=\(surface.value as? String ?? "")")
        if portrait {
            app.buttons["playback.orientation"].tap()
            XCTAssertTrue(wait { !self.isLandscape(app) })
        }
        let before = metric("time", surface: surface)
        // 竖屏小窗只有 220 高，居中的上一集/播放/下一集占了正中间：按在 40% 的高度会按到播放钮，
        // 变成暂停而不是长按画面。竖屏改按上半部分没有按钮的空白处
        let holdY: CGFloat = portrait ? 0.25 : 0.4
        surface.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: holdY)).press(forDuration: 4)
        XCTAssertTrue((surface.value as? String)?.contains("长按 3×") == true,
                      "4K long press matches the configured gesture boost rate (default 3×); status=\(surface.value as? String ?? "")")
        XCTAssertEqual(metric("rate", surface: surface), 1.5, accuracy: 0.01, "Release restores the selected rate")
        XCTAssertGreaterThan(metric("time", surface: surface), before + 3, "The decoder must advance during the hold")
        XCTAssertLessThan(metric("boostAVSyncPeak", surface: surface), 0.3,
                          "The actual 4K fixture must keep audio and video together during acceleration")
        assertControlsStayHidden(in: app)
        let resumed = metric("time", surface: surface)
        XCTAssertTrue(wait(timeout: 20) { self.metric("time", surface: surface) > resumed + 2 })
        XCTAssertTrue(wait { abs(self.metric("avsync", surface: surface)) < 0.2 },
                      "Releasing long press must leave audio and video synchronized")
        XCTAssertFalse((surface.value as? String ?? "").contains("error=播放"))

        // Exercise the same acceleration with the controls already hidden.
        // The HUD must use the same top placement in both states.
        assertControlsStayHidden(in: app)
        let hiddenStart = metric("time", surface: surface)
        surface.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).press(forDuration: 4)
        XCTAssertEqual(metric("rate", surface: surface), 1.5, accuracy: 0.01)
        XCTAssertGreaterThan(metric("time", surface: surface), hiddenStart + 3)
        assertControlsStayHidden(in: app)
        revealPlaybackControls(in: app, surface: surface)
        XCTAssertEqual(pause.value as? String, "playing", "A single tap reveals controls without pausing")
    }

    /// The fixture is an actual 3840×2160 H.264/AAC video, served with delayed Range responses.
    func testRapidSeeksKeep4KVideoPlaying() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["HPLAYER_UI_TEST_URL"] = "http://127.0.0.1:8765/range/seek-4k-fixture.mp4"
        app.launchEnvironment["HPLAYER_UI_TEST_115_HEADERS"] = "1"
        app.launchEnvironment["HPLAYER_UI_TEST_115_COOKIE"] = "UID=ui-test; CID=ui-test; SEID=ui-test; KID=ui-test"
        app.launchEnvironment["HPLAYER_UI_TEST_KEEP_CONTROLS_VISIBLE"] = "1"
        app.launchEnvironment["HPLAYER_UI_TEST_PREFETCH_KB"] = "256"
        app.launchEnvironment["HPLAYER_UI_TEST_STALE_EOF_ON_SEEK"] = "1"
        app.launchEnvironment["HPLAYER_UI_TEST_AUTO_NEXT"] = "1"
        app.launch()

        let surface = app.otherElements["playback.surface"]
        let pause = app.buttons["playback.playPause"]
        XCTAssertTrue(wait(timeout: 60) {
            surface.exists && (pause.value as? String) == "playing" && app.staticTexts["4K"].exists
                && self.metric("time", surface: surface) > 1 && app.sliders.firstMatch.isEnabled
        }, "The 4K fixture should start; status=\(surface.value as? String ?? "")")
        let before = metric("time", surface: surface)
        swipe(surface, from: CGVector(dx: 0.2, dy: 0.42), to: CGVector(dx: 0.48, dy: 0.42))
        swipe(surface, from: CGVector(dx: 0.2, dy: 0.42), to: CGVector(dx: 0.58, dy: 0.42))
        revealPlaybackControls(in: app, surface: surface)
        XCTAssertTrue(wait(timeout: 45) {
            let time = self.metric("time", surface: surface)
            return time > before + 25 && time < 80 && app.staticTexts["测试影片"].exists
        }, "Rapid 4K seeks should stay in the same video; status=\(surface.value as? String ?? "")")
        let landed = metric("time", surface: surface)
        XCTAssertTrue(wait(timeout: 20) { self.metric("time", surface: surface) > landed + 1 })
        XCTAssertFalse(app.staticTexts["测试下一集"].exists)
        XCTAssertTrue(app.staticTexts["4K"].exists)
    }

    func testReplayButtonAfterRapidForwardSeeks() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["HPLAYER_UI_TEST_URL"] = "http://127.0.0.1:8765/range/seek-fixture.mkv"
        app.launchEnvironment["HPLAYER_UI_TEST_115_HEADERS"] = "1"
        app.launchEnvironment["HPLAYER_UI_TEST_115_COOKIE"] = "UID=ui-test; CID=ui-test; SEID=ui-test; KID=ui-test"
        app.launchEnvironment["HPLAYER_UI_TEST_KEEP_CONTROLS_VISIBLE"] = "1"
        app.launchEnvironment["HPLAYER_UI_TEST_PREFETCH_KB"] = "256"
        app.launch()

        let surface = app.otherElements["playback.surface"]
        let pause = app.buttons["playback.playPause"]
        XCTAssertTrue(wait(timeout: 40) {
            surface.exists && (pause.value as? String) == "playing"
                && self.metric("time", surface: surface) > 1 && app.sliders.firstMatch.isEnabled
        })
        for _ in 0..<3 {
            swipe(surface, from: CGVector(dx: 0.06, dy: 0.42), to: CGVector(dx: 0.94, dy: 0.42))
        }
        revealPlaybackControls(in: app, surface: surface)
        XCTAssertTrue(wait(timeout: 40) {
            self.metric("time", surface: surface) > 298 && (pause.value as? String) == "paused"
        }, "The video should finish normally after reaching the tail; status=\(surface.value as? String ?? "")")

        pause.tap()
        XCTAssertTrue(wait(timeout: 30) {
            let time = self.metric("time", surface: surface)
            return time > 0.5 && time < 10 && (pause.value as? String) == "playing"
        }, "Play should restart the same video without leaving the player; status=\(surface.value as? String ?? "")")
        let replayed = metric("time", surface: surface)
        XCTAssertTrue(wait { self.metric("time", surface: surface) > replayed + 2 })
        XCTAssertTrue(app.staticTexts["测试影片"].exists)
    }

    /// 像 115 上的 4K MKV 一样：索引在文件末尾、每个请求都要等一会儿、经过本机中转。
    /// 大跨度往后滑要落在目标附近接着播；滑过头只停在结尾前，播完后往回滑还能继续播。
    func testFarSeekInMKVThroughRelay() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["HPLAYER_UI_TEST_URL"] = "http://127.0.0.1:8765/range/seek-fixture.mkv"
        app.launchEnvironment["HPLAYER_UI_TEST_115_HEADERS"] = "1"
        app.launchEnvironment["HPLAYER_UI_TEST_115_COOKIE"] = "UID=ui-test; CID=ui-test; SEID=ui-test; KID=ui-test"
        app.launchEnvironment["HPLAYER_UI_TEST_KEEP_CONTROLS_VISIBLE"] = "1"
        // 缓存调小：和 4K 原画一样，大跨度跳转必须重新向服务器要数据（先读文件末尾的索引，再读目标位置）
        app.launchEnvironment["HPLAYER_UI_TEST_PREFETCH_KB"] = "256"
        app.launch()
        addTeardownBlock {
            if self.testRun?.hasSucceeded == false {
                let hierarchy = XCTAttachment(string: app.debugDescription)
                hierarchy.lifetime = .keepAlways
                self.add(hierarchy)
                let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
                screenshot.lifetime = .keepAlways
                self.add(screenshot)
            }
        }

        let surface = app.otherElements["playback.surface"]
        let pause = app.buttons["playback.playPause"]
        XCTAssertTrue(wait(timeout: 40) {
            surface.exists && (pause.value as? String) == "playing"
                && self.metric("time", surface: surface) > 1 && app.sliders.firstMatch.isEnabled
        }, "MKV should start playing through the relay; status=\(surface.value as? String ?? "")")

        // 300 秒的片子滑满一屏是 180 秒；滑七成大约往后 120 秒，是关键帧跳转
        let before = metric("time", surface: surface)
        swipe(surface, from: CGVector(dx: 0.12, dy: 0.42), to: CGVector(dx: 0.82, dy: 0.42))
        XCTAssertTrue(wait { (surface.value as? String)?.contains("快进") == true })
        XCTAssertTrue(wait(timeout: 30) {
            let time = self.metric("time", surface: surface)
            return time > before + 80 && time < 280
        }, "Far seek should land near the target, not at the end; before=\(before) status=\(surface.value as? String ?? "")")
        let landed = metric("time", surface: surface)
        XCTAssertTrue(wait(timeout: 15) { self.metric("time", surface: surface) > landed + 2 },
                      "Playback should keep going after the far seek; status=\(surface.value as? String ?? "")")

        // 连着滑两次、远远超过结尾：最多停在结尾前 5 秒，播完后停在结尾
        swipe(surface, from: CGVector(dx: 0.06, dy: 0.42), to: CGVector(dx: 0.94, dy: 0.42))
        swipe(surface, from: CGVector(dx: 0.06, dy: 0.42), to: CGVector(dx: 0.94, dy: 0.42))
        revealPlaybackControls(in: app, surface: surface)
        XCTAssertTrue(wait(timeout: 30) { self.metric("time", surface: surface) > 290 },
                      "Overshooting should stop just before the end; status=\(surface.value as? String ?? "")")
        XCTAssertTrue(wait(timeout: 20) { (pause.value as? String) == "paused" },
                      "The video should finish; status=\(surface.value as? String ?? "")")

        // 播完以后往回滑：要接着播，不能卡在结尾
        swipe(surface, from: CGVector(dx: 0.82, dy: 0.42), to: CGVector(dx: 0.12, dy: 0.42))
        revealPlaybackControls(in: app, surface: surface)
        XCTAssertTrue(wait(timeout: 30) {
            let time = self.metric("time", surface: surface)
            return time > 120 && time < 260 && (pause.value as? String) == "playing"
        }, "Swiping back after the end should resume playback; status=\(surface.value as? String ?? "")")
        let resumed = metric("time", surface: surface)
        XCTAssertTrue(wait(timeout: 15) { self.metric("time", surface: surface) > resumed + 2 },
                      "Playback should advance again after leaving the end; status=\(surface.value as? String ?? "")")
    }

    /// 竖屏时 16:9 的片子要铺满小窗。以前画面只有小窗的 82% 宽（左右黑边），
    /// 上下各露出一条垫在下面的小窗（画中画）图层，里面是开播时放进去的那一帧画面。
    func testPictureFillsTheFrameInPortraitAndLandscape() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["HPLAYER_UI_TEST_URL"] = "http://127.0.0.1:8765/range/seek-fixture.mp4"
        app.launchEnvironment["HPLAYER_UI_TEST_115_HEADERS"] = "1"
        app.launchEnvironment["HPLAYER_UI_TEST_115_COOKIE"] = "UID=ui-test; CID=ui-test; SEID=ui-test; KID=ui-test"
        app.launchEnvironment["HPLAYER_UI_TEST_KEEP_CONTROLS_VISIBLE"] = "1"
        app.launch()

        let surface = app.otherElements["playback.surface"]
        let pause = app.buttons["playback.playPause"]
        let orientation = app.buttons["playback.orientation"]
        XCTAssertTrue(wait(timeout: 60) {
            surface.exists && self.isLandscape(app) && (pause.value as? String) == "playing"
                && self.metric("time", surface: surface) > 1 && self.metric("aspect", surface: surface) > 1.7
        }, "The 16:9 fixture must be playing in landscape; status=\(surface.value as? String ?? "")")

        // 横屏：整块画面图层就是整个窗口，16:9 的画面顶到上下边、左右居中
        func assertFillsLandscape(_ note: String) {
            let window = surface.frame
            let status = surface.value as? String ?? ""
            XCTAssertEqual(metric("canvasW", surface: surface), window.width, accuracy: 1, "\(note): \(status)")
            XCTAssertEqual(metric("canvasH", surface: surface), window.height, accuracy: 1, "\(note): \(status)")
            XCTAssertEqual(metric("pictureH", surface: surface), window.height, accuracy: 1, "\(note): \(status)")
            XCTAssertEqual(metric("pictureW", surface: surface), window.height * 16 / 9, accuracy: 2, "\(note): \(status)")
            XCTAssertEqual(metric("pictureX", surface: surface) + metric("pictureW", surface: surface) / 2,
                           window.width / 2, accuracy: 1, "\(note): \(status)")
        }
        assertFillsLandscape("Landscape before rotating")
        let landscape = surface.frame

        orientation.tap()
        XCTAssertTrue(wait { !self.isLandscape(app) && orientation.label == "横屏" }, "The player should turn to portrait")
        XCTAssertTrue(wait {
            let frame = surface.frame
            return abs(frame.height - frame.width * 9 / 16) < 1.5
                && abs(self.metric("pictureW", surface: surface) - frame.width) < 1
                && abs(self.metric("pictureH", surface: surface) - frame.height) < 1.5
        }, "A 16:9 video must fill a 16:9 inline frame; frame=\(surface.frame) status=\(surface.value as? String ?? "")")
        let portrait = surface.frame
        let status = surface.value as? String ?? ""
        XCTAssertEqual(metric("pictureX", surface: surface), 0, accuracy: 1, "No bar on the left: \(status)")
        XCTAssertEqual(metric("pictureY", surface: surface), 0, accuracy: 1, "Nothing shows above the picture: \(status)")
        // 整块画面图层高度正好盖住小窗；它比视频宽出来的部分（自带的黑边）伸到小窗外面、被裁掉
        XCTAssertEqual(metric("canvasH", surface: surface), portrait.height, accuracy: 1.5, status)
        XCTAssertEqual(metric("canvasW", surface: surface), portrait.height * landscape.width / landscape.height,
                       accuracy: 2, "The canvas keeps its landscape shape: \(status)")
        XCTAssertLessThanOrEqual(metric("canvasX", surface: surface), 0.5, "The canvas covers the frame from the left edge: \(status)")
        XCTAssertLessThan(portrait.height, app.windows.firstMatch.frame.height * 0.5)
        snapshot("Portrait-picture-fills-frame")

        orientation.tap()
        XCTAssertTrue(wait { self.isLandscape(app) && orientation.label == "竖屏" }, "The player should turn back to landscape")
        XCTAssertTrue(wait { abs(self.metric("canvasW", surface: surface) - surface.frame.width) < 1 },
                      "The canvas must return to full size; status=\(surface.value as? String ?? "")")
        assertFillsLandscape("Landscape after rotating back")
    }

    /// 竖拍的视频：小窗跟着变高，最高到正方形；画面立在正中、不放大，下面的信息页还在。
    func testVerticalVideoGetsATallerFrameInPortrait() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["HPLAYER_UI_TEST_URL"] = "http://127.0.0.1:8765/range/portrait-fixture.mp4"
        app.launchEnvironment["HPLAYER_UI_TEST_115_HEADERS"] = "1"
        app.launchEnvironment["HPLAYER_UI_TEST_115_COOKIE"] = "UID=ui-test; CID=ui-test; SEID=ui-test; KID=ui-test"
        app.launchEnvironment["HPLAYER_UI_TEST_KEEP_CONTROLS_VISIBLE"] = "1"
        app.launch()

        let surface = app.otherElements["playback.surface"]
        let pause = app.buttons["playback.playPause"]
        let orientation = app.buttons["playback.orientation"]
        XCTAssertTrue(wait(timeout: 60) {
            surface.exists && self.isLandscape(app) && (pause.value as? String) == "playing"
                && self.metric("time", surface: surface) > 1
                && abs(self.metric("aspect", surface: surface) - 9.0 / 16.0) < 0.01
        }, "The 9:16 fixture must be playing in landscape; status=\(surface.value as? String ?? "")")
        let window = surface.frame
        XCTAssertEqual(metric("pictureH", surface: surface), window.height, accuracy: 1, "Landscape: the picture is as tall as the screen")
        XCTAssertEqual(metric("pictureW", surface: surface), window.height * 9 / 16, accuracy: 2)

        orientation.tap()
        XCTAssertTrue(wait { !self.isLandscape(app) && orientation.label == "横屏" }, "The player should turn to portrait")
        XCTAssertTrue(wait {
            let frame = surface.frame
            return abs(frame.height - frame.width) < 1.5 && abs(self.metric("pictureH", surface: surface) - frame.height) < 1.5
        }, "A vertical video gets a square inline frame; frame=\(surface.frame) status=\(surface.value as? String ?? "")")
        let frame = surface.frame
        let status = surface.value as? String ?? ""
        XCTAssertEqual(metric("pictureW", surface: surface), frame.height * 9 / 16, accuracy: 2, "The picture keeps its shape: \(status)")
        XCTAssertEqual(metric("pictureX", surface: surface) + metric("pictureW", surface: surface) / 2, frame.width / 2,
                       accuracy: 1, "The picture stands in the middle: \(status)")
        XCTAssertLessThanOrEqual(metric("canvasH", surface: surface), frame.height + 1.5, "The canvas is not enlarged: \(status)")
        XCTAssertLessThanOrEqual(frame.height, app.windows.firstMatch.frame.height * 0.5 + 1)
        XCTAssertTrue(app.buttons["playback.quality"].isHittable, "The info page stays below the taller frame")
        snapshot("Portrait-vertical-video")
    }

    /// 播放器在独立窗口里真横屏：播放器窗口宽大于高（播放期间主窗口是隐藏的，只有这一个窗口）
    private func isLandscape(_ app: XCUIApplication) -> Bool {
        let frame = app.windows.firstMatch.frame
        return frame.width > frame.height
    }

    /// 弹出层的弹簧动画走完再截图，云端构建产物里能直接看到真机渲染的效果
    private func snapshot(_ name: String) {
        Thread.sleep(forTimeInterval: 0.7)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func debugText(_ app: XCUIApplication) -> String {
        app.staticTexts["player.debug"].exists ? app.staticTexts["player.debug"].label : "(no debug label)"
    }

    private func isPortraitWindow(_ app: XCUIApplication) -> Bool {
        let frame = app.windows.firstMatch.frame
        return frame.height > frame.width
    }

    private func swipe(_ surface: XCUIElement, from: CGVector, to: CGVector) {
        surface.coordinate(withNormalizedOffset: from)
            .press(forDuration: 0.05, thenDragTo: surface.coordinate(withNormalizedOffset: to))
    }

    private func wait(timeout: TimeInterval = 15, _ predicate: @escaping () -> Bool) -> Bool {
        XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in predicate() }, object: nil)], timeout: timeout) == .completed
    }

    private func seconds(_ text: String) -> Double {
        text.split(separator: ":").reduce(0) { $0 * 60 + (Double($1) ?? 0) }
    }

    private func metric(_ name: String, surface: XCUIElement) -> Double {
        let text = surface.value as? String ?? ""
        return text.components(separatedBy: ";").compactMap { part -> Double? in
            let components = part.trimmingCharacters(in: .whitespaces).components(separatedBy: "=")
            return components.count == 2 && components[0] == name ? Double(components[1]) : nil
        }.first ?? -1
    }
}
