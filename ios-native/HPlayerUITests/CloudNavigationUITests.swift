import XCTest

final class CloudNavigationUITests: XCTestCase {
    /// 登录了 115 时网盘页本身就是根目录：不用再点入口，文件直接显示；子目录的面包屑第一级回到网盘页
    func testCloudRootShowsFilesDirectlyAndBreadcrumbReturnsToIt() {
        let app = launchCloud()
        defer { app.terminate() }
        let cloud = app.tabButton("网盘")
        let movies = app.buttons["library.file.100"]
        XCTAssertTrue(movies.waitForExistence(timeout: 25), "Signed in, the Cloud tab lists the root folder directly")
        XCTAssertTrue(app.buttons["library.account"].exists, "The account strip sits above the files")
        XCTAssertTrue(app.buttons["cloud.offline"].exists && app.buttons["cloud.batchCleanup"].exists && app.buttons["cloud.recycleBin"].exists, "Quick entries stay on the root")
        XCTAssertFalse(app.buttons["cloud.transfers"].exists, "The transfer center is gone")
        XCTAssertFalse(app.buttons["cloud.browse"].exists, "There is no separate browse entry any more")
        XCTAssertTrue(cloud.isHittable && cloud.isSelected)
        attach("CloudNavigation-root")

        movies.tap()
        let scienceFiction = app.buttons["library.file.101"]
        XCTAssertTrue(scienceFiction.waitForExistence(timeout: 10))
        XCTAssertTrue(app.navigationBars["电影"].exists)
        XCTAssertTrue(app.buttons["library.menu"].firstMatch.isHittable)
        XCTAssertFalse(cloud.isHittable, "A folder covers the Cloud tab")
        scienceFiction.tap()
        XCTAssertTrue(app.buttons["library.file.science-fiction"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["科幻"].exists)
        XCTAssertEqual(app.buttons.matching(identifier: "library.menu").count, 1)
        attach("CloudNavigation-nested")

        app.buttons["library.crumb.0"].tap()
        XCTAssertTrue(movies.waitForExistence(timeout: 5) && movies.isHittable, "The root breadcrumb returns to the Cloud tab")
        XCTAssertTrue(app.buttons["library.menu"].firstMatch.isHittable)
        XCTAssertTrue(cloud.isHittable && cloud.isSelected)

        app.buttons["library.file.200"].tap()
        XCTAssertTrue(app.buttons["library.file.episode"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["library.crumb.0"].isHittable)
        XCTAssertFalse(app.buttons["library.crumb.100"].exists, "The new sibling must not inherit the old breadcrumb path")

        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5))
        edge.press(forDuration: 0.05,
                   thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)),
                   withVelocity: .slow, thenHoldForDuration: 0.3)
        XCTAssertTrue(app.buttons["library.file.episode"].isHittable, "A cancelled swipe stays in the folder")
        XCTAssertTrue(app.buttons["library.menu"].firstMatch.isHittable)
        XCTAssertFalse(cloud.isHittable)
        edge.press(forDuration: 0.05,
                   thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)),
                   withVelocity: .slow, thenHoldForDuration: 0.1)
        XCTAssertTrue(movies.waitForExistence(timeout: 5) && movies.isHittable)
        XCTAssertTrue(cloud.isHittable && cloud.isSelected)
        attach("CloudNavigation-returned")
    }

    func testFastListingWhilePushingAndReopeningFolder() {
        let app = launchCloud(fastFolder: "100")
        defer { app.terminate() }
        let folder = app.buttons["library.file.100"]
        let menu = app.buttons["library.menu"].firstMatch
        var positions: [CGRect] = []
        var rootActionsReady = true
        for visit in 1...2 {
            XCTAssertTrue(folder.waitForExistence(timeout: 25))
            if menu.exists && menu.isHittable && app.buttons["cloud.search"].isHittable {
                positions.append(menu.frame)
            } else {
                rootActionsReady = false
            }
            folder.tap()
            XCTAssertTrue(app.navigationBars["电影"].waitForExistence(timeout: 5))
            XCTAssertTrue(app.buttons["library.file.test-dir-1"].waitForExistence(timeout: 10))
            XCTAssertTrue(app.staticTexts["library.summary"].firstMatch.label.contains("287 个文件夹"))
            XCTAssertTrue(menu.isHittable)
            XCTAssertEqual(app.buttons.matching(identifier: "library.menu").count, 1)
            XCTAssertFalse(app.buttons["cloud.search"].exists)
            positions.append(menu.frame)
            XCTAssertGreaterThan(menu.iconInkRatio(), 0.012)
            attach("CloudNavigation-fast-list-\(visit)")
            if visit == 1 { app.navigationBars.buttons.firstMatch.tap() }
        }
        menu.tap()
        let select = app.buttons["选择"].firstMatch
        XCTAssertTrue(select.waitForExistence(timeout: 5) && select.isEnabled)
        XCTAssertTrue(app.buttons["刷新"].firstMatch.isEnabled)
        XCTAssertFalse(app.buttons["把此文件夹加入首页"].firstMatch.isEnabled)
        select.tap()
        XCTAssertTrue(app.buttons["完成"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["完成"].firstMatch.tap()
        XCTAssertTrue(menu.waitForExistence(timeout: 5) && menu.isHittable)
        XCTAssertTrue(rootActionsReady, "进入和返回时根页的搜索与更多按钮都应可用")
        if #available(iOS 26.0, *) {
            let back = app.navigationBars.buttons.firstMatch
            XCTAssertEqual(menu.frame.midY, back.frame.midY, accuracy: 2, "更多与原生返回键应垂直对齐")
            XCTAssertEqual(app.staticTexts["library.folderTitle"].label, "电影")
            for frame in positions {
                XCTAssertEqual(frame.midX, menu.frame.midX, accuracy: 1, "进出文件夹时更多按钮应在同一位置")
                XCTAssertEqual(frame.midY, menu.frame.midY, accuracy: 1)
            }
        }
    }

    func testRootActionsAfterReturningFromFolder() {
        let app = launchCloud()
        defer { app.terminate() }
        let folder = app.buttons["library.file.100"]
        XCTAssertTrue(folder.waitForExistence(timeout: 25))
        folder.tap()
        XCTAssertTrue(app.buttons["library.file.101"].waitForExistence(timeout: 10))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(folder.waitForExistence(timeout: 5))
        app.buttons["library.menu"].firstMatch.tap()
        let select = app.buttons["选择"].firstMatch
        XCTAssertTrue(select.waitForExistence(timeout: 5) && select.isEnabled)
        select.tap()
        XCTAssertTrue(app.buttons["完成"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["library.menu"].exists)
        app.buttons["完成"].tap()
        XCTAssertTrue(app.buttons["cloud.search"].waitForExistence(timeout: 5))
        app.buttons["cloud.search"].tap()
        XCTAssertTrue(app.textFields["search.query"].waitForExistence(timeout: 10))
        app.buttons["search.back"].tap()
        XCTAssertTrue(folder.waitForExistence(timeout: 5) && folder.isHittable)
        XCTAssertTrue(app.buttons["library.menu"].firstMatch.isHittable)
    }

    func testCurrentFolderMenuIsUsableWhileItsFilesAreLoading() {
        let app = launchCloud(loadingFolder: "101")
        defer { app.terminate() }
        let movies = app.buttons["library.file.100"]
        XCTAssertTrue(movies.waitForExistence(timeout: 25))
        movies.tap()
        let child = app.buttons["library.file.101"]
        XCTAssertTrue(child.waitForExistence(timeout: 10))
        let menu = app.buttons["library.menu"].firstMatch
        XCTAssertTrue(menu.isHittable)
        child.tap()
        let loading = app.descendants(matching: .any)["library.loading"].firstMatch
        XCTAssertTrue(loading.waitForExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["科幻"].exists)
        XCTAssertEqual(app.buttons.matching(identifier: "library.menu").count, 1)
        XCTAssertTrue(menu.isHittable)
        XCTAssertFalse(app.buttons["library.menu.compact"].exists)
        XCTAssertGreaterThan(menu.iconInkRatio(), 0.012, "加载中必须能看见三个点，不能只剩下玻璃底")
        attach("CloudNavigation-folder-loading")
        menu.tap()
        let offline = app.buttons["离线下载"].firstMatch
        XCTAssertTrue(offline.waitForExistence(timeout: 5))
        let actions = ["新建文件夹", "选择", "把此文件夹加入首页", "刷新"]
        for title in actions {
            let action = app.buttons[title].firstMatch
            XCTAssertTrue(action.exists, title)
            XCTAssertFalse(action.isEnabled, title)
        }
        XCTAssertTrue(offline.isEnabled)
        XCTAssertTrue(app.buttons["回收站"].firstMatch.isEnabled)
        attach("CloudNavigation-folder-loading-menu")
        offline.tap()
        XCTAssertTrue(app.navigationBars["离线下载"].waitForExistence(timeout: 5))
        XCTAssertFalse(menu.exists, "离开目录后不应覆盖离线下载的导航栏")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(loading.waitForExistence(timeout: 5))
        XCTAssertTrue(menu.isHittable)

        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(child.waitForExistence(timeout: 5))
        XCTAssertTrue(menu.isHittable)
        menu.tap()
        XCTAssertTrue(app.buttons["选择"].firstMatch.waitForExistence(timeout: 5))
        for title in actions {
            XCTAssertTrue(app.buttons[title].firstMatch.isEnabled, title)
        }
        attach("CloudNavigation-folder-ready-menu")
    }

    /// 批量清理从网盘根页进入，支持进度条拖动调整阈值与空文件夹开关，返回后回到网盘根页
    func testCloudBatchCleanupEntryOpensAndCustomizesThreshold() {
        let app = launchCloud()
        defer { app.terminate() }
        let cloud = app.tabButton("网盘")
        let entry = app.buttons["cloud.batchCleanup"]
        XCTAssertTrue(entry.waitForExistence(timeout: 25))
        entry.tap()
        XCTAssertTrue(app.navigationBars["批量清理"].waitForExistence(timeout: 10))
        XCTAssertFalse(cloud.isHittable)

        let emptyFolderSwitch = app.switches["cloud.cleanup.toggleEmptyFolders"]
        XCTAssertTrue(emptyFolderSwitch.waitForExistence(timeout: 5))

        let slider = app.sliders["cloud.cleanup.slider"]
        XCTAssertTrue(slider.waitForExistence(timeout: 5))

        let thresholdValue = app.staticTexts["cloud.cleanup.thresholdValue"]
        XCTAssertTrue(thresholdValue.waitForExistence(timeout: 5))

        let tick200 = app.buttons["cloud.cleanup.tick.200"]
        XCTAssertTrue(tick200.waitForExistence(timeout: 5))
        tick200.tap()
        XCTAssertEqual(thresholdValue.label, "200 MB")

        let tick50 = app.buttons["cloud.cleanup.tick.50"]
        XCTAssertTrue(tick50.exists)
        tick50.tap()
        XCTAssertEqual(thresholdValue.label, "50 MB")

        slider.adjust(toNormalizedSliderPosition: 0.75)
        XCTAssertNotEqual(thresholdValue.label, "50 MB")
        tick50.tap()
        XCTAssertEqual(thresholdValue.label, "50 MB")

        attach("CloudNavigation-batch-cleanup")

        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(entry.waitForExistence(timeout: 5) && entry.isHittable)
        XCTAssertTrue(cloud.isHittable && cloud.isSelected)
    }

    /// 离线下载从网盘页进，返回后网盘根页和标签栏都回来
    func testCloudOfflineEntryReturnsToCloudRoot() {
        let app = launchCloud()
        defer { app.terminate() }
        let cloud = app.tabButton("网盘")
        let offline = app.buttons["cloud.offline"]
        XCTAssertTrue(offline.waitForExistence(timeout: 25))
        offline.tap()
        XCTAssertTrue(app.navigationBars["离线下载"].waitForExistence(timeout: 10))
        XCTAssertFalse(cloud.isHittable)
        // 右上角的 ＋ 要真的画出来（真机上出现过只剩玻璃圆）
        let add = app.buttons["library.offline.add"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        let ink = add.iconInkRatio()
        attach("CloudNavigation-offline-add")
        XCTAssertGreaterThan(ink, 0.02, "The offline ＋ button must draw its icon; ink=\(ink)")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(offline.waitForExistence(timeout: 5) && offline.isHittable)
        XCTAssertTrue(cloud.isHittable && cloud.isSelected)
        attach("CloudNavigation-offline-returned")
    }

    /// 本机视频（含正在下载）在「我的」页
    func testMineLocalVideosOpensAndReturns() {
        let app = launchCloud()
        defer { app.terminate() }
        let mine = app.tabButton("我的")
        XCTAssertTrue(mine.waitForExistence(timeout: 25))
        mine.tap()
        let local = app.buttons["mine.local"]
        XCTAssertTrue(local.waitForExistence(timeout: 10))
        local.tap()
        XCTAssertTrue(app.descendants(matching: .any)["screen.local"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["本机视频"].exists)
        XCTAssertFalse(mine.isHittable)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(local.waitForExistence(timeout: 5) && local.isHittable)
        XCTAssertTrue(mine.isHittable && mine.isSelected)
        attach("CloudNavigation-local-returned")
    }

    private func launchCloud(loadingFolder: String? = nil, fastFolder: String? = nil) -> XCUIApplication {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["HPLAYER_DESIGN_SCREEN"] = "library"
        app.launchEnvironment["HPLAYER_UI_TEST_LOADING_FOLDER"] = loadingFolder
        app.launchEnvironment["HPLAYER_UI_TEST_FAST_FOLDER"] = fastFolder
        if fastFolder != nil { app.launchEnvironment["HPLAYER_DESIGN_STYLE"] = "light" }
        app.launch()
        return app
    }

    private func attach(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
