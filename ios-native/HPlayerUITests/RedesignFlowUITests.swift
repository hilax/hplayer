import XCTest
import UIKit

final class RedesignFlowUITests: XCTestCase {
    func testHomeCarouselChangesTheAmbientBackground() throws {
        let app = launch("home")
        defer { app.terminate() }
        let position = app.descendants(matching: .any)["home.carouselPosition"].firstMatch
        XCTAssertTrue(position.waitForExistence(timeout: 25))
        XCTAssertTrue(app.buttons["home.heroPlay"].waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 2)
        let before = XCUIScreen.main.screenshot()
        let firstPosition = try XCTUnwrap(position.value as? String)

        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.28))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.28))
        start.press(forDuration: 0.05, thenDragTo: end)
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            guard let current = position.value as? String else { return false }
            return current != firstPosition
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 10), .completed)
        Thread.sleep(forTimeInterval: 2)
        let after = XCUIScreen.main.screenshot()
        let firstColor = try backgroundSample(before)
        let secondColor = try backgroundSample(after)
        let difference = zip(firstColor, secondColor).reduce(0) { $0 + abs($1.0 - $1.1) }
        XCTAssertGreaterThan(difference, 10, "The page colour should follow the selected artwork")

        for (name, screenshot) in [("Home artwork tint first cover", before), ("Home artwork tint next cover", after)] {
            let attachment = XCTAttachment(screenshot: screenshot)
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    /// 首页头部：搜索框紧贴在轮播上方；上滑后频道条收起、搜索框固定在顶端；左右滑换频道。
    func testHomeHeaderPinsSearchAndPagesSwipe() throws {
        let app = launch("home")
        defer { app.terminate() }
        let search = app.descendants(matching: .any)["home.search"].firstMatch
        let compactSearch = app.buttons["home.search.compact"].firstMatch
        let play = app.buttons["home.heroPlay"].firstMatch
        let channel = app.descendants(matching: .any)["home.channel.recommend"].firstMatch
        let missav = app.buttons["home.channel.missav"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 25))
        XCTAssertTrue(play.waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 1)
        let restSearch = search.frame
        let restChannel = channel.frame
        let gap = play.frame.minY - restSearch.maxY
        XCTAssertGreaterThanOrEqual(gap, 0, "The carousel must not slide under the search bar")
        XCTAssertLessThanOrEqual(gap, 30, "The carousel starts right below the search bar (gap \(gap))")
        XCTAssertTrue(channel.isHittable)
        XCTAssertFalse(app.buttons["home.sources"].exists, "Header + button is removed")
        XCTAssertFalse(compactSearch.isHittable, "Compact search stays hidden while large search bar is visible")
        XCTAssertLessThanOrEqual(missav.frame.maxX, app.frame.width - 12, "MissAV must fit without clipping at rest")

        let low = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
        let high = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
        low.press(forDuration: 0.05, thenDragTo: high, withVelocity: .slow, thenHoldForDuration: 0.3)
        Thread.sleep(forTimeInterval: 1)
        XCTAssertTrue(channel.isHittable, "The channel row stays pinned when scrolling up")
        XCTAssertEqual(channel.frame.minY, restChannel.minY, accuracy: 1.5, "Pinned channel row does not jump vertically")
        XCTAssertFalse(search.isHittable, "Large search bar collapses when scrolling up")
        XCTAssertTrue(compactSearch.isHittable, "Compact search button appears in the top-right corner")
        XCTAssertGreaterThanOrEqual(compactSearch.frame.minX, missav.frame.maxX - 1, "Compact search must not cover MissAV")
        XCTAssertEqual(compactSearch.frame.midY, channel.frame.midY, accuracy: 4, "Compact search aligns vertically with channel bar")
        let pinnedShot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        pinnedShot.name = "Home header pinned"
        pinnedShot.lifetime = .keepAlways
        add(pinnedShot)

        compactSearch.tap()
        XCTAssertTrue(app.textFields["search.query"].waitForExistence(timeout: 10), "Tapping compact search opens search")
        app.buttons["search.back"].tap()
        XCTAssertTrue(wait { compactSearch.isHittable }, "Closing search returns to pinned header")

        high.press(forDuration: 0.05, thenDragTo: low, withVelocity: .fast, thenHoldForDuration: 0.1)
        high.press(forDuration: 0.05, thenDragTo: low, withVelocity: .fast, thenHoldForDuration: 0.1)
        XCTAssertTrue(wait { search.isHittable }, "Scrolling back down restores large search bar")
        XCTAssertFalse(compactSearch.isHittable, "Compact search hides once large search bar returns")
        Thread.sleep(forTimeInterval: 0.5)
        // 在货架标题那一行横滑（不碰横滑货架和轮播），翻到下一个频道
        let screen = app.frame
        let titles = ["home.shelf.continue", "home.shelf.trending", "home.shelf.movies", "home.shelf.watchlist"]
            .map { app.descendants(matching: .any)[$0].firstMatch }
        let title = try XCTUnwrap(titles.first { $0.exists && $0.frame.minY > 200 && $0.frame.maxY < screen.maxY - 120 },
                                  "A shelf title is on screen")
        let row = title.frame.midY / screen.height
        let right = app.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: row))
        let left = app.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: row))
        right.press(forDuration: 0.05, thenDragTo: left, withVelocity: .fast, thenHoldForDuration: 0.1)
        XCTAssertTrue(app.descendants(matching: .any)["anime.search"].firstMatch.waitForExistence(timeout: 5),
                      "Swiping left moves from 推荐 to 动漫")
    }

    func testHomeCarouselSwipeKeepsTheShelvesInPlace() throws {
        continueAfterFailure = false
        let app = launch("home")
        defer { app.terminate() }
        let position = app.descendants(matching: .any)["home.carouselPosition"].firstMatch
        XCTAssertTrue(position.waitForExistence(timeout: 25))
        let movies = app.staticTexts["home.shelf.movies"].firstMatch
        XCTAssertTrue(movies.waitForExistence(timeout: 10))
        let shelfFrame = movies.frame
        let before = position.value as? String

        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.28))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.28))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            (position.value as? String) != before
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 10), .completed)
        XCTAssertEqual(movies.frame.minY, shelfFrame.minY, accuracy: 1, "Swiping the carousel must not scroll the page")
        // Only the visible slide is exposed, so its play button is the one found.
        let play = app.buttons["home.heroPlay"].firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1)
        XCTAssertTrue(play.isHittable)
        // The whole card is the play target and it settled on a whole page, not half a page away.
        XCTAssertEqual(play.frame.minX, 16, accuracy: 3, "The carousel must settle on a whole page")
        XCTAssertLessThanOrEqual(play.frame.maxY, position.frame.maxY + 8, "The tap target stays inside the card")
        XCTAssertFalse(app.buttons["影片选项"].exists, "The carousel has no buttons of its own; options live in the long-press menu")
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = "Home carousel after swipe"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    func testHomeCarouselAdvancesOnItsOwn() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["HPLAYER_DESIGN_SCREEN"] = "home"
        app.launchEnvironment["HPLAYER_CAROUSEL_AUTOPLAY"] = "1"
        app.launch()
        defer { app.terminate() }
        let position = app.descendants(matching: .any)["home.carouselPosition"].firstMatch
        XCTAssertTrue(position.waitForExistence(timeout: 25))
        let before = position.value as? String
        let advanced = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            (position.value as? String) != before
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [advanced], timeout: 12), .completed, "The carousel turns the page by itself")
    }

    private func backgroundSample(_ screenshot: XCUIScreenshot) throws -> [Int] {
        let image = try XCTUnwrap(screenshot.image.cgImage)
        // The narrow left margin at the very top carries the ambient colour of the current slide.
        let rect = CGRect(x: CGFloat(image.width / 100), y: CGFloat(image.height * 5 / 100),
                          width: CGFloat(max(1, image.width / 100)), height: CGFloat(max(1, image.height / 100)))
        let sample = try XCTUnwrap(image.cropping(to: rect))
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = try XCTUnwrap(CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8,
                                              bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.interpolationQuality = .high
        context.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return pixel.prefix(3).map(Int.init)
    }

    func testNavigationTitleDoesNotRepeatInContent() {
        let app = launch("metadata")
        defer { app.terminate() }
        XCTAssertTrue(app.navigationBars["资料来源"].waitForExistence(timeout: 20))
        let page = app.scrollViews.firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 5))
        XCTAssertFalse(page.staticTexts["资料来源"].exists)
        XCTAssertFalse(app.staticTexts["METADATA SOURCES"].exists)
    }

    func testSourcePanelAndFilmMatchingRoute() {
        let emptyApp = launch("home-empty")
        let emptyAdd = emptyApp.buttons["添加影片"].firstMatch
        XCTAssertTrue(emptyAdd.waitForExistence(timeout: 20))
        emptyAdd.tap()
        for title in ["导入本机视频", "添加 115 文件夹", "打开磁力链接"] {
            XCTAssertTrue(emptyApp.buttons[title].waitForExistence(timeout: 5), "Add menu should show \(title)")
        }
        XCTAssertFalse(emptyApp.buttons["开始全盘扫描"].exists, "Home's add menu only concerns playable content")
        emptyApp.terminate()

        let app = launch("home")
        defer { app.terminate() }
        // 轮播卡片上没有按钮：长按卡片直接弹出合并后的菜单，无需再点「更多选项」二次弹层。
        XCTAssertTrue(app.buttons["home.heroPlay"].firstMatch.waitForExistence(timeout: 20))
        app.buttons["home.heroPlay"].firstMatch.press(forDuration: 1.2)
        let match = app.buttons["匹配封面"].firstMatch
        XCTAssertTrue(match.waitForExistence(timeout: 5), "Long-pressing a featured slide shows its menu")
        XCTAssertFalse(app.buttons["更多选项"].exists, "Redundant MediaActionSheet should be removed")
        XCTAssertTrue(app.buttons["从首页移除"].firstMatch.exists || app.buttons["删除本机文件"].firstMatch.exists)
        match.tap()
        XCTAssertTrue(app.textFields["metadata.query"].waitForExistence(timeout: 5))
    }

    func testBatchSelectionExcludesFoldersAndUpdatesPlayCount() {
        // 导入流程里的目录选择：只能选视频，文件夹点不了
        let app = launch("files-import")
        defer { app.terminate() }
        let selected = app.buttons["播放所选 · 2 项"]
        XCTAssertTrue(selected.waitForExistence(timeout: 20))
        XCTAssertFalse(app.buttons["library.file.dir-1"].exists)
        app.buttons["library.file.movie-0"].tap()
        XCTAssertTrue(app.buttons["播放所选 · 1 项"].exists)
        app.buttons["全选"].tap()
        XCTAssertTrue(app.buttons["播放所选 · 4 项"].exists)
        app.buttons["全不选"].tap()
        let empty = app.buttons["播放所选 · 0 项"]
        XCTAssertTrue(empty.exists)
        XCTAssertFalse(empty.isEnabled)
    }

    func testFileManagementSelectionCountsItemsAndGatesSingleItemActions() {
        let app = launch("files-select")
        defer { app.terminate() }
        let title = app.staticTexts["library.selectionTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 20))
        XCTAssertEqual(title.label, "已选 3 项")
        // 选了多项：能移动、复制、删除，但不能重命名，也不能看单个文件的信息
        XCTAssertTrue(app.buttons["library.dock.move"].isEnabled)
        XCTAssertTrue(app.buttons["library.dock.delete"].isEnabled)
        XCTAssertFalse(app.buttons["library.dock.rename"].isEnabled)
        XCTAssertFalse(app.buttons["library.dock.info"].isEnabled)
        // 取消一个视频和文件夹，只剩一个视频：重命名和信息可用
        app.buttons["library.file.movie-1"].tap()
        app.buttons["library.file.dir-3"].tap()
        XCTAssertTrue(wait { title.label == "已选 1 项" })
        XCTAssertTrue(app.buttons["library.dock.rename"].isEnabled)
        XCTAssertTrue(app.buttons["library.dock.info"].isEnabled)
        // 全选之后再全不选：没有选中项时，删除不可用
        app.buttons["全选"].tap()
        XCTAssertTrue(wait { title.label == "已选 7 项" })
        app.buttons["全不选"].tap()
        XCTAssertTrue(wait { title.label == "选择项目" })
        XCTAssertFalse(app.buttons["library.dock.delete"].isEnabled)
    }

    func testRecycleBinSelectionShowsRestoreAndPermanentDelete() {
        let app = launch("recycle")
        defer { app.terminate() }
        let summary = app.staticTexts["library.recycle.dock.summary"]
        XCTAssertTrue(summary.waitForExistence(timeout: 20))
        XCTAssertEqual(summary.label, "已选 2 项")
        XCTAssertTrue(app.buttons["library.recycle.restore"].isEnabled)
        XCTAssertTrue(app.buttons["library.recycle.delete"].isEnabled)
        // 全部取消选择后，底部的操作栏消失
        app.buttons["library.recycle.row.9003"].tap()
        app.buttons["library.recycle.row.9004"].tap()
        XCTAssertTrue(wait { !app.buttons["library.recycle.restore"].exists })
    }

    func testOfflineTasksSwitchBetweenRunningDoneAndFailed() {
        let app = launch("offline")
        defer { app.terminate() }
        let running = app.buttons["library.offline.segment.running"]
        XCTAssertTrue(running.waitForExistence(timeout: 20))
        XCTAssertTrue(running.isSelected)
        XCTAssertEqual(running.label, "进行中 3")
        XCTAssertEqual(app.buttons["library.offline.segment.done"].label, "已完成 2")
        XCTAssertEqual(app.buttons["library.offline.segment.failed"].label, "失败 1")
        app.buttons["library.offline.segment.done"].tap()
        XCTAssertTrue(wait { app.buttons["library.offline.segment.done"].isSelected })
        app.buttons["library.offline.segment.failed"].tap()
        XCTAssertTrue(wait { app.buttons["library.offline.segment.failed"].isSelected })
        XCTAssertFalse(running.isSelected)
        XCTAssertEqual(app.buttons["library.offline.segment.done"].label, "已完成 2")
        XCTAssertEqual(app.buttons["library.offline.segment.failed"].label, "失败 1")
    }

    func testOfflineRemovalFollowsTheSelectedMenuAndCancels() {
        let app = launch("offline")
        defer { app.terminate() }
        let title = app.staticTexts["删除这个离线任务？"].firstMatch
        let rows = [
            ("8e3f1c7a92b04d5e6f8091a2b3c4d5e6f7081920", "Dune.Part.Two.2024.2160p.WEB-DL.mkv"),
            ("5b8d2a41c7e9f03b6a1d4c8e2f7a9b3c5d6e7f80", "Severance.S02.Complete.1080p"),
        ]
        var positions: [CGFloat] = []
        for (index, row) in rows.enumerated() {
            let menu = app.buttons["library.offline.menu.\(row.0)"].firstMatch
            XCTAssertTrue(menu.waitForExistence(timeout: 20))
            menu.tap()
            let delete = app.buttons["删除任务"].firstMatch
            XCTAssertTrue(delete.waitForExistence(timeout: 5))
            delete.tap()
            XCTAssertTrue(title.waitForExistence(timeout: 5))
            XCTAssertTrue(app.buttons["仅删除任务"].firstMatch.isHittable)
            XCTAssertTrue(app.buttons["删除任务和已下载的文件"].firstMatch.isHittable)
            XCTAssertEqual(app.staticTexts["library.offline.confirm.name"].label, row.1)
            positions.append(title.frame.midY)
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = "Offline-confirm-\(index)"
            shot.lifetime = .keepAlways
            add(shot)
            app.buttons["取消"].firstMatch.tap()
            XCTAssertTrue(wait { !title.exists })
            XCTAssertEqual(app.buttons["library.offline.segment.running"].label, "进行中 3")
        }
        XCTAssertGreaterThan(abs(positions[1] - positions[0]), 40, "确认操作应跟随不同的任务菜单")
    }

    private func wait(_ predicate: @escaping () -> Bool) -> Bool {
        XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in predicate() }, object: nil)], timeout: 10) == .completed
    }

    func testPlayerPanelsCloseBackToPlayback() {
        let app = launch("portrait")
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["playback.more"].waitForExistence(timeout: 20))
        // 竖屏「…」包含自动 HDR 和定时关闭，提前缓存、复制诊断信息不在竖屏出现
        app.buttons["playback.more"].tap()
        let sleepEnd = app.buttons["playback.sleep.end"]
        XCTAssertTrue(sleepEnd.waitForExistence(timeout: 5), "The ellipsis opens the sleep timer menu")
        XCTAssertTrue(app.switches["playback.autoHDR"].exists)
        XCTAssertTrue(app.buttons["playback.sleep.off"].exists)
        XCTAssertFalse(app.buttons["提前缓存"].exists)
        sleepEnd.tap()
        XCTAssertTrue(wait { !sleepEnd.exists }, "Picking an option closes the menu")
        // 五个快捷入口（清晰度、倍速、字幕、画面比例、解码）都在按钮旁边弹出菜单，不再是底部面板
        let dismiss = { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.97)).tap() }

        let speedCell = app.buttons["playback.speed"]
        XCTAssertGreaterThanOrEqual(speedCell.frame.height, 44)
        speedCell.tap()
        let rate = app.buttons["playback.speed.1.5"]
        XCTAssertTrue(rate.waitForExistence(timeout: 5), "The speed entry opens a menu next to it")
        XCTAssertFalse(app.staticTexts["播放设置"].exists, "No bottom settings sheet any more")
        XCTAssertFalse(app.buttons["关闭设置"].exists)
        XCTAssertFalse(app.staticTexts["提前缓存"].exists, "Read-ahead is a landscape-only setting")
        XCTAssertGreaterThanOrEqual(rate.frame.minY, speedCell.frame.maxY - 1, "The menu opens right under its entry")
        rate.tap()
        XCTAssertTrue(wait { !rate.exists }, "Picking a speed closes the menu")

        app.buttons["playback.quality"].tap()
        XCTAssertTrue(app.staticTexts["清晰度"].waitForExistence(timeout: 5))
        dismiss()
        XCTAssertTrue(wait { !app.staticTexts["清晰度"].exists }, "Tapping outside closes the menu")

        app.buttons["playback.tracks"].tap()
        let subtitleOff = app.buttons["playback.subtitle.off"]
        XCTAssertTrue(subtitleOff.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["音轨"].firstMatch.exists)
        subtitleOff.tap()
        XCTAssertTrue(subtitleOff.exists, "Choosing a subtitle keeps the menu open so several can be tried")
        dismiss()
        XCTAssertTrue(wait { !subtitleOff.exists })

        let aspect = app.buttons["playback.aspect"]
        XCTAssertTrue(aspect.waitForExistence(timeout: 5))
        XCTAssertTrue(aspect.isHittable)
        XCTAssertGreaterThanOrEqual(aspect.frame.height, 44)
        aspect.tap()
        let zoom = app.sliders["画面缩放"]
        XCTAssertTrue(zoom.waitForExistence(timeout: 5))
        let fill = app.buttons["playback.aspect.fill"]
        XCTAssertTrue(fill.exists)
        fill.tap()
        XCTAssertTrue(zoom.exists, "Choosing a ratio keeps the menu open so the zoom can be adjusted")
        dismiss()
        XCTAssertTrue(wait { !zoom.exists })

        app.buttons["playback.decoding"].tap()
        let hardware = app.buttons["playback.decoding.hardware"]
        XCTAssertTrue(hardware.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["playback.decoding.software"].exists)
        dismiss()
        XCTAssertTrue(wait { !hardware.exists })

        // 选集和动漫详情页、片库详情页一致：「全部」平滑展开成抽屉网格，展开后有正序 / 倒序与自动连播，再点收起
        let all = app.buttons["playback.episodes.all"]
        if all.waitForExistence(timeout: 5) {
            let collapsedShot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            collapsedShot.name = "Portrait episodes collapsed"
            collapsedShot.lifetime = .keepAlways
            add(collapsedShot)
            all.tap()
            XCTAssertTrue(app.buttons["playback.episodes.descending"].waitForExistence(timeout: 5), "Expanded episodes show the order toggle")
            XCTAssertTrue(app.switches["playback.episodes.autoNext"].exists)
            let expandedShot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            expandedShot.name = "Portrait episodes expanded"
            expandedShot.lifetime = .keepAlways
            add(expandedShot)
            all.tap()
            XCTAssertTrue(wait { !app.buttons["playback.episodes.descending"].exists }, "Collapsing hides the order toggle")
        }
        XCTAssertTrue(app.buttons["playback.playPause"].isHittable)
    }

    private func launch(_ screen: String) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["HPLAYER_DESIGN_SCREEN"] = screen
        app.launchEnvironment["HPLAYER_DESIGN_STYLE"] = "dark"
        app.launchEnvironment["HPLAYER_UI_TEST_115_HEADERS"] = "1"
        app.launchEnvironment["HPLAYER_UI_TEST_115_COOKIE"] = "UID=ui-test; CID=ui-test; SEID=ui-test; KID=ui-test"
        app.launchEnvironment["HPLAYER_UI_TEST_URL"] = "http://127.0.0.1:8765/hls-fixture/index.m3u8"
        app.launch()
        return app
    }
}
