import CoreGraphics
import UIKit
import UIKit.UIGestureRecognizerSubclass
import XCTest
@testable import HPlayer

private final class SyntheticTouch: UITouch {
    var mockLocationInWindow: CGPoint

    init(location: CGPoint) {
        self.mockLocationInWindow = location
        super.init()
    }

    override func location(in view: UIView?) -> CGPoint {
        mockLocationInWindow
    }
}

@MainActor
final class PlaybackGesturePrefsTests: XCTestCase {
    private func makeDefaults() -> UserDefaults {
        let suite = "PlaybackGesturePrefsTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    func testDefaultSettingsPersistCustomizationsAndResetCleanly() {
        let defaults = makeDefaults()
        let store = PlaybackGestureStore(defaults: defaults)
        XCTAssertEqual(store.settings, .default)
        XCTAssertTrue(store.settings.isDefault)
        XCTAssertEqual(store.settings.summaryText, "默认")

        store.settings.doubleTapAction = .playPause
        store.settings.doubleTapStep = .s15
        store.settings.longPressBoostRate = .r25
        store.settings.longPressExtra = .slideToSeek
        store.settings.seekSensitivity = .fast
        store.settings.leftVerticalAction = .volume
        store.settings.rightVerticalAction = .brightness
        store.settings.disableVerticalInPortrait = true
        store.settings.lockDisablesAllGestures = true

        let reloaded = PlaybackGestureStore(defaults: defaults)
        XCTAssertEqual(reloaded.settings, store.settings)
        XCTAssertFalse(reloaded.settings.isDefault)
        XCTAssertEqual(reloaded.settings.summaryText, "双击暂停 · 长按 2.5×")

        reloaded.resetToDefaults()
        XCTAssertEqual(reloaded.settings, .default)
        XCTAssertEqual(PlaybackGesturePrefs.load(from: defaults), .default)
        XCTAssertEqual(reloaded.settings.summaryText, "默认")
    }

    func testDisablingDoubleTapAndLongPressUpdatesSummary() {
        var settings = PlaybackGestureSettings.default
        settings.doubleTapAction = .off
        settings.longPressBoostEnabled = false
        settings.leftVerticalAction = .off
        settings.rightVerticalAction = .off
        XCTAssertFalse(settings.hasAnyVerticalAction)
        XCTAssertEqual(settings.summaryText, "无双击")
    }

    func testDoubleTapRegionSplitsIntoEqualThirds() {
        let settings = PlaybackGestureSettings.default
        XCTAssertEqual(settings.doubleTapRegion(at: 50, width: 300), .left)
        XCTAssertEqual(settings.doubleTapRegion(at: 99, width: 300), .left)
        XCTAssertEqual(settings.doubleTapRegion(at: 150, width: 300), .center)
        XCTAssertEqual(settings.doubleTapRegion(at: 201, width: 300), .right)
        XCTAssertEqual(settings.doubleTapRegion(at: 290, width: 300), .right)
        XCTAssertEqual(settings.doubleTapRegion(at: 0, width: 0), .center)
    }

    func testVerticalAxisMappingAndPortraitGuard() {
        var settings = PlaybackGestureSettings.default
        XCTAssertEqual(settings.verticalAction(at: 60, width: 300, isLandscape: false), .brightness)
        XCTAssertEqual(settings.verticalAction(at: 240, width: 300, isLandscape: false), .volume)

        settings.leftVerticalAction = .volume
        settings.rightVerticalAction = .brightness
        XCTAssertEqual(settings.verticalAction(at: 60, width: 300, isLandscape: true), .volume)
        XCTAssertEqual(settings.verticalAction(at: 240, width: 300, isLandscape: true), .brightness)

        settings.disableVerticalInPortrait = true
        XCTAssertEqual(settings.verticalAction(at: 60, width: 300, isLandscape: false), .off)
        XCTAssertEqual(settings.verticalAction(at: 240, width: 300, isLandscape: false), .off)
        XCTAssertEqual(settings.verticalAction(at: 60, width: 300, isLandscape: true), .volume)
    }

    func testSeekSensitivityAndPullDownCancelThreshold() {
        let precise = PlaybackSeekSensitivity.precise.seekRange(duration: 1800)
        let standard = PlaybackSeekSensitivity.standard.seekRange(duration: 1800)
        let fast = PlaybackSeekSensitivity.fast.seekRange(duration: 1800)
        XCTAssertLessThan(precise, standard)
        XCTAssertLessThan(standard, fast)
        XCTAssertEqual(standard, 540, accuracy: 0.01)

        var settings = PlaybackGestureSettings.default
        XCTAssertFalse(settings.shouldCancelSeek(translationY: 30, surfaceHeight: 400))
        XCTAssertTrue(settings.shouldCancelSeek(translationY: 90, surfaceHeight: 400))

        settings.pullDownToCancelSeek = false
        XCTAssertFalse(settings.shouldCancelSeek(translationY: 160, surfaceHeight: 400))
    }

    func testCorruptedStoredValuesFallbackSafelyToDefaults() {
        let defaults = makeDefaults()
        defaults.set("invalid_mode", forKey: PlaybackGesturePrefs.Key.doubleTapAction)
        defaults.set(999, forKey: PlaybackGesturePrefs.Key.doubleTapStep)
        defaults.set("99x", forKey: PlaybackGesturePrefs.Key.longPressBoostRate)
        defaults.set("unknown", forKey: PlaybackGesturePrefs.Key.pinchAction)

        let loaded = PlaybackGesturePrefs.load(from: defaults)
        XCTAssertEqual(loaded, .default)
    }

    func testBoostLockTrackerSwipeUpLocksAndSwipeDownUnlocks() {
        var tracker = PlaybackBoostLockTracker()
        XCTAssertEqual(PlaybackGestureSettings.default.longPressExtra, .swipeUpToLock)

        // 自适应阈值：竖屏小窗（221pt）约 35.36pt，横屏（393pt）封顶 48pt
        XCTAssertEqual(PlaybackBoostLockTracker.verticalThreshold(forSurfaceHeight: 221), 221 * 0.16, accuracy: 0.01)
        XCTAssertEqual(PlaybackBoostLockTracker.verticalThreshold(forSurfaceHeight: 393), 48, accuracy: 0.01)
        XCTAssertEqual(PlaybackBoostLockTracker.verticalThreshold(forSurfaceHeight: 120), 28, accuracy: 0.01)
        XCTAssertEqual(PlaybackBoostLockTracker.verticalThreshold(forSurfaceHeight: 0), 48, accuracy: 0.01)

        // 1. 未锁定时长按：上滑预告 -> 微抖动滞后保持 -> 滑回取消 -> 再上滑松手锁定
        XCTAssertTrue(tracker.beginHold())
        XCTAssertTrue(tracker.showsHUD(boosting: true))
        XCTAssertEqual(tracker.updateDrag(translationY: -30, surfaceHeight: 221, allowsSwipeToLock: true), .none)
        XCTAssertEqual(tracker.updateDrag(translationY: -36, surfaceHeight: 221, allowsSwipeToLock: true), .primedLock)
        XCTAssertTrue(tracker.isLockPrimed)
        XCTAssertEqual(tracker.updateDrag(translationY: -30, surfaceHeight: 221, allowsSwipeToLock: true), .none)
        XCTAssertTrue(tracker.isLockPrimed, "Hysteresis should keep lock primed on tiny reverse jitter")
        XCTAssertEqual(tracker.updateDrag(translationY: -20, surfaceHeight: 221, allowsSwipeToLock: true), .unprimedLock)
        XCTAssertFalse(tracker.isLockPrimed)
        XCTAssertEqual(tracker.updateDrag(translationY: -40, surfaceHeight: 221, allowsSwipeToLock: true), .primedLock)
        XCTAssertEqual(tracker.endHold(allowsSwipeToLock: true), .locked)
        XCTAssertTrue(tracker.isLocked)
        XCTAssertFalse(tracker.isLockPrimed)
        XCTAssertFalse(tracker.showsHUD(boosting: true), "Hands-off locked playback must hide the boost HUD")

        // 2. 已锁定时再次长按期间显示「快进中 · 下滑取消」，不下滑直接松手则保持锁定并重新隐藏
        XCTAssertFalse(tracker.beginHold())
        XCTAssertTrue(tracker.isHoldingUnlock)
        XCTAssertTrue(tracker.showsHUD(boosting: true), "Holding again while locked should show the swipe-down hint")
        XCTAssertEqual(tracker.updateDrag(translationY: -60, surfaceHeight: 393, allowsSwipeToLock: true), .none)
        XCTAssertEqual(tracker.updateDrag(translationY: 30, surfaceHeight: 393, allowsSwipeToLock: true), .none)
        XCTAssertEqual(tracker.endHold(allowsSwipeToLock: true), .none)
        XCTAssertTrue(tracker.isLocked)
        XCTAssertFalse(tracker.isHoldingUnlock)
        XCTAssertFalse(tracker.showsHUD(boosting: true))

        // 3. 系统取消长按 -> 仍保持锁定且隐藏提示
        XCTAssertFalse(tracker.beginHold())
        XCTAssertTrue(tracker.showsHUD(boosting: true))
        tracker.cancelHold()
        XCTAssertTrue(tracker.isLocked)
        XCTAssertFalse(tracker.showsHUD(boosting: true))

        // 4. 已锁定时长按下滑超过阈值 -> 立即解锁并隐藏提示，且同一次按住内再上滑不会误重锁
        XCTAssertFalse(tracker.beginHold())
        XCTAssertTrue(tracker.showsHUD(boosting: true))
        XCTAssertEqual(tracker.updateDrag(translationY: 48, surfaceHeight: 393, allowsSwipeToLock: true), .unlocked)
        XCTAssertFalse(tracker.isLocked)
        XCTAssertFalse(tracker.isHoldingUnlock)
        XCTAssertFalse(tracker.showsHUD(boosting: false))
        XCTAssertEqual(tracker.updateDrag(translationY: -80, surfaceHeight: 393, allowsSwipeToLock: true), .none)
        XCTAssertEqual(tracker.endHold(allowsSwipeToLock: true), .none)
        XCTAssertFalse(tracker.isLocked)

        // 5. 关闭上滑锁定偏好时上滑不会锁定，但若曾锁定仍允许下滑解锁或 reset
        XCTAssertTrue(tracker.beginHold())
        XCTAssertEqual(tracker.updateDrag(translationY: -80, surfaceHeight: 393, allowsSwipeToLock: false), .none)
        XCTAssertEqual(tracker.endHold(allowsSwipeToLock: false), .none)
        XCTAssertFalse(tracker.isLocked)

        XCTAssertTrue(tracker.beginHold())
        _ = tracker.updateDrag(translationY: -60, surfaceHeight: 393, allowsSwipeToLock: true)
        XCTAssertEqual(tracker.endHold(allowsSwipeToLock: true), .locked)
        tracker.reset()
        XCTAssertFalse(tracker.isLocked)
    }

    func testSeekHapticTrackerSpatialHysteresisVelocityMajorOriginAndBoundaries() {
        var pan = SeekHapticTracker(mode: .pan)
        XCTAssertEqual(pan.begin(at: 100, duration: 3600, positionPt: 0, now: 10.0), .begin)

        // Small jitter below pan step (10pt) -> no tick
        XCTAssertNil(pan.update(target: 105, duration: 3600, positionPt: 5.0, now: 10.05))

        // Slow drag (12pt in 0.2s = 60 pt/s < 140) -> .tick(.slow)
        XCTAssertEqual(pan.update(target: 112, duration: 3600, positionPt: 12.0, now: 10.25), .tick(speed: .slow))
        // Tremor immediately after firing -> hysteresis prevents double fire
        XCTAssertNil(pan.update(target: 111, duration: 3600, positionPt: 11.2, now: 10.28))

        // Faster drag (15pt in 0.05s = 300 pt/s) -> .tick(.normal)
        XCTAssertEqual(pan.update(target: 125, duration: 3600, positionPt: 27.0, now: 10.30), .tick(speed: .normal))

        // Ultra-fast drag within < 24ms -> throttled AND anchor does NOT advance
        XCTAssertNil(pan.update(target: 140, duration: 3600, positionPt: 38.0, now: 10.31))
        // Once >= 24ms passes, even 0.5pt more (>= 10pt from anchor 27.0) fires immediately
        XCTAssertEqual(pan.update(target: 141, duration: 3600, positionPt: 38.5, now: 10.33), .tick(speed: .normal))

        // Sustained fast drag (667 pt/s >= 480) -> 4th tick is .tick(.fast), 5th tick becomes .majorTick
        XCTAssertEqual(pan.update(target: 155, duration: 3600, positionPt: 58.5, now: 10.36), .tick(speed: .fast))
        XCTAssertEqual(pan.update(target: 170, duration: 3600, positionPt: 78.5, now: 10.39), .majorTick)

        // Return toward origin (0pt) after leaving >= 16pt -> emits .origin once and resets tick stride
        XCTAssertEqual(pan.update(target: 101, duration: 3600, positionPt: 3.0, now: 10.60), .origin)
        XCTAssertNil(pan.update(target: 100, duration: 3600, positionPt: 0.0, now: 10.65))

        // Flipping directly across origin (-5pt from positive anchor) also emits .origin
        XCTAssertEqual(pan.update(target: 120, duration: 3600, positionPt: 20.0, now: 10.75), .tick(speed: .normal))
        XCTAssertEqual(pan.update(target: 95, duration: 3600, positionPt: -6.0, now: 10.80), .origin)

        // Start & end boundary deduplication
        XCTAssertEqual(pan.update(target: 0, duration: 3600, positionPt: -200.0, now: 10.90), .boundary)
        XCTAssertNil(pan.update(target: 0, duration: 3600, positionPt: -220.0, now: 10.95))
        XCTAssertEqual(pan.update(target: 3595, duration: 3600, upperBound: 3595, positionPt: 200.0, now: 11.05), .boundary)
        XCTAssertNil(pan.update(target: 3595, duration: 3600, upperBound: 3595, positionPt: 215.0, now: 11.10))

        // End after moving >= 0.5s -> .commit
        XCTAssertEqual(pan.end(finalTarget: 135), .commit)
        XCTAssertFalse(pan.isActive)

        // Small jitter (< 0.5s) -> no commit haptic
        _ = pan.begin(at: 50, duration: 3600, positionPt: 0, now: 20.0)
        XCTAssertNil(pan.end(finalTarget: 50.3))

        // Scrubber mode uses tighter 8pt step
        var scrubber = SeekHapticTracker(mode: .scrubber)
        XCTAssertEqual(scrubber.begin(at: 0, duration: 3600, positionPt: 0, now: 30.0), .begin)
        XCTAssertNil(scrubber.update(target: 10, duration: 3600, positionPt: 7.5, now: 30.05))
        XCTAssertEqual(scrubber.update(target: 12, duration: 3600, positionPt: 8.5, now: 30.10), .tick(speed: .slow))
        scrubber.reset()
        XCTAssertFalse(scrubber.isActive)
        XCTAssertNil(scrubber.end(finalTarget: 500))
    }

    func testSeekHapticTrackerTimeFallbackAndPlayerHapticsLifecycle() {
        XCTAssertEqual(SeekHapticTracker.stepSeconds(for: 0), 10.0)
        XCTAssertEqual(SeekHapticTracker.stepSeconds(for: 20), 1.0)
        XCTAssertEqual(SeekHapticTracker.stepSeconds(for: 120), 3.0)
        XCTAssertEqual(SeekHapticTracker.stepSeconds(for: 600), 5.0)
        XCTAssertEqual(SeekHapticTracker.stepSeconds(for: 3600), 10.0)

        var tracker = SeekHapticTracker(mode: .pan)
        XCTAssertEqual(tracker.begin(at: 100, duration: 3600, now: 10.0), .begin)
        XCTAssertNil(tracker.update(target: 108, duration: 3600, now: 10.05))
        XCTAssertEqual(tracker.update(target: 111, duration: 3600, now: 10.10), .tick(speed: .normal))
        XCTAssertEqual(tracker.update(target: 122, duration: 3600, now: 10.15), .tick(speed: .normal))
        XCTAssertEqual(tracker.update(target: 133, duration: 3600, now: 10.20), .tick(speed: .normal))
        XCTAssertEqual(tracker.update(target: 144, duration: 3600, now: 10.25), .tick(speed: .normal))
        XCTAssertEqual(tracker.update(target: 155, duration: 3600, now: 10.30), .majorTick)
        XCTAssertEqual(tracker.update(target: 101, duration: 3600, now: 10.40), .origin)
        XCTAssertEqual(tracker.update(target: 0, duration: 3600, now: 10.50), .boundary)
        XCTAssertEqual(tracker.end(finalTarget: 101), .commit)

        // Smoke test PlayerHaptics lifecycle on Simulator/device without crashes
        PlayerHaptics.warmUp()
        PlayerHaptics.prepareForSeek()
        for event in [
            SeekHapticEvent.begin,
            .tick(speed: .slow),
            .tick(speed: .normal),
            .tick(speed: .fast),
            .majorTick,
            .origin,
            .boundary,
            .commit,
            .cancelToggle(cancelled: true),
            .cancelToggle(cancelled: false),
        ] {
            PlayerHaptics.fire(event)
        }
        PlayerHaptics.fire(nil)
        PlayerHaptics.tap()
        PlayerHaptics.cooldown()
    }

    func testPanResolverPreservesFastFlickDisplacementAndAvoidsZeroMove() {
        // Fast single-frame horizontal flick: previously panBase = translation zeroed moveX out
        let fastFlick = PlaybackPanResolver.resolve(
            translation: CGPoint(x: 48, y: 4),
            horizontalAllowed: true,
            verticalAllowed: true,
            isEnded: true
        )
        guard case .lock(let axis, let base) = fastFlick else {
            return XCTFail("Expected fast horizontal flick to lock, got \(fastFlick)")
        }
        XCTAssertEqual(axis, .horizontal)
        XCTAssertEqual(base.x, PlaybackPanResolver.horizontalLockDistance, accuracy: 0.01)
        XCTAssertEqual(48 - base.x, 40, accuracy: 0.01, "Fast flick must retain displacement beyond deadzone")
        XCTAssertEqual(base.y, 4, accuracy: 0.01)

        // Leftward fast flick keeps negative sign cleanly
        let leftFlick = PlaybackPanResolver.resolve(
            translation: CGPoint(x: -36, y: -2),
            horizontalAllowed: true,
            verticalAllowed: true,
            isEnded: true
        )
        XCTAssertEqual(leftFlick, .lock(axis: .horizontal, base: CGPoint(x: -8, y: -2)))

        // Slow drag locking right at threshold starts smoothly at 0 without jump
        let slowLock = PlaybackPanResolver.resolve(
            translation: CGPoint(x: 8, y: 1),
            horizontalAllowed: true,
            verticalAllowed: true,
            isEnded: false
        )
        XCTAssertEqual(slowLock, .lock(axis: .horizontal, base: CGPoint(x: 8, y: 1)))
    }

    func testPanResolverToleratesInitialVerticalRollBeforeHorizontalSeek() {
        // Slight vertical thumb roll (~10pt) with both axes allowed must stay undecided instead of hijacking seek
        let earlyRoll = PlaybackPanResolver.resolve(
            translation: CGPoint(x: 6, y: 10),
            horizontalAllowed: true,
            verticalAllowed: true,
            isEnded: false
        )
        XCTAssertEqual(earlyRoll, .undecided)

        // Next sample straightens out horizontally -> locks to horizontal seek
        let horizontalFollowUp = PlaybackPanResolver.resolve(
            translation: CGPoint(x: 20, y: 11),
            horizontalAllowed: true,
            verticalAllowed: true,
            isEnded: false
        )
        XCTAssertEqual(horizontalFollowUp, .lock(axis: .horizontal, base: CGPoint(x: 8, y: 11)))

        // When vertical is disallowed (bottom edge / locked / vertical off), an initial 14pt vertical wobble
        // must NOT abort the gesture so the subsequent horizontal swipe still recognizes seek.
        let edgeWobble = PlaybackPanResolver.resolve(
            translation: CGPoint(x: 7, y: 14),
            horizontalAllowed: true,
            verticalAllowed: false,
            isEnded: false
        )
        XCTAssertEqual(edgeWobble, .undecided)

        let edgeFollowUp = PlaybackPanResolver.resolve(
            translation: CGPoint(x: 24, y: 15),
            horizontalAllowed: true,
            verticalAllowed: false,
            isEnded: false
        )
        XCTAssertEqual(edgeFollowUp, .lock(axis: .horizontal, base: CGPoint(x: 8, y: 15)))

        // Genuine steep vertical pull from system edge (>= 36pt) is still rejected
        let steepSystemPull = PlaybackPanResolver.resolve(
            translation: CGPoint(x: 5, y: 40),
            horizontalAllowed: true,
            verticalAllowed: false,
            isEnded: false
        )
        XCTAssertEqual(steepSystemPull, .reject)

        // Normal vertical swipe still locks cleanly once >= 12pt
        let normalVertical = PlaybackPanResolver.resolve(
            translation: CGPoint(x: 3, y: -18),
            horizontalAllowed: true,
            verticalAllowed: true,
            isEnded: false
        )
        XCTAssertEqual(normalVertical, .lock(axis: .vertical, base: CGPoint(x: 3, y: -12)))
    }

    func testBezelEdgeDetectionAndLongPressGating() {
        let landscapeBounds = CGRect(x: 0, y: 0, width: 852, height: 393)
        XCTAssertTrue(PlaybackPanGestureRecognizer.isBezelEdge(
            pointInWindow: CGPoint(x: 10, y: 200),
            windowBounds: landscapeBounds,
            sideWidth: PlaybackGestureSurface.sideEdgeZone,
            verticalHeight: PlaybackGestureSurface.systemEdgeZone
        ))
        XCTAssertTrue(PlaybackPanGestureRecognizer.isBezelEdge(
            pointInWindow: CGPoint(x: 840, y: 200),
            windowBounds: landscapeBounds,
            sideWidth: PlaybackGestureSurface.sideEdgeZone,
            verticalHeight: PlaybackGestureSurface.systemEdgeZone
        ))
        XCTAssertFalse(PlaybackPanGestureRecognizer.isBezelEdge(
            pointInWindow: CGPoint(x: 426, y: 200),
            windowBounds: landscapeBounds,
            sideWidth: PlaybackGestureSurface.sideEdgeZone,
            verticalHeight: PlaybackGestureSurface.systemEdgeZone
        ))

        // Long press must not hijack pan when playback cannot boost (e.g. paused)
        let surface = PlaybackGestureSurface(
            status: "",
            canBeginLongPress: false,
            allowSimultaneousPanWithLongPress: false,
            onTap: {},
            onBoost: { _ in },
            onPan: { _ in }
        )
        let coordinator = surface.makeCoordinator()
        let pan = PlaybackPanGestureRecognizer()
        let longPress = UILongPressGestureRecognizer()
        coordinator.panRecognizer = pan
        coordinator.longPressRecognizer = longPress
        XCTAssertFalse(coordinator.gestureRecognizerShouldBegin(longPress))
        XCTAssertTrue(coordinator.gestureRecognizerShouldBegin(pan))

        var playableSurface = surface
        playableSurface.canBeginLongPress = true
        coordinator.parent = playableSurface
        XCTAssertTrue(coordinator.gestureRecognizerShouldBegin(longPress))
    }

    func testPanRecognizerStaysReadyAfterTapAndRecognizesImmediateSwipeAndFastFlick() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 852, height: 393))
        let surfaceView = UIView(frame: window.bounds)
        window.addSubview(surfaceView)

        var deliveredEvents: [PlaybackPanEvent] = []
        let surface = PlaybackGestureSurface(
            status: "",
            allowSimultaneousPanWithLongPress: true,
            onTap: {},
            onBoost: { _ in },
            onPan: { deliveredEvents.append($0) }
        )
        let coordinator = surface.makeCoordinator()
        var pan = attachLandscapePan(to: surfaceView, coordinator: coordinator)
        let tap = UITapGestureRecognizer()
        let doubleTap = UITapGestureRecognizer()
        let longPress = UILongPressGestureRecognizer()
        coordinator.tapRecognizer = tap
        coordinator.doubleTapRecognizer = doubleTap
        coordinator.longPressRecognizer = longPress

        // A brief diagonal wobble leaves both native tap recognizers eligible.
        let tapTouch = SyntheticTouch(location: CGPoint(x: 420, y: 200))
        let event = UIEvent()
        pan.touchesBegan([tapTouch], with: event)
        tapTouch.mockLocationInWindow = CGPoint(x: 428, y: 211)
        pan.touchesMoved([tapTouch], with: event)
        XCTAssertEqual(pan.state, .possible)
        XCTAssertTrue(coordinator.gestureRecognizerShouldBegin(doubleTap))
        pan.touchesEnded([tapTouch], with: event)
        XCTAssertEqual(pan.state, .possible, "A short tap must leave pan immediately ready for a follow-up swipe")
        XCTAssertFalse(pan.shouldBlockTap)
        XCTAssertTrue(coordinator.gestureRecognizerShouldBegin(tap))
        XCTAssertTrue(coordinator.gestureRecognizerShouldBegin(doubleTap))

        // A follow-up swipe can start diagonally before settling into a horizontal drag.
        let swipeTouch = SyntheticTouch(location: CGPoint(x: 360, y: 200))
        pan.touchesBegan([swipeTouch], with: event)
        swipeTouch.mockLocationInWindow = CGPoint(x: 372, y: 215)
        pan.touchesMoved([swipeTouch], with: event)
        XCTAssertEqual(pan.state, .possible)
        XCTAssertFalse(pan.shouldBlockTap)

        swipeTouch.mockLocationInWindow = CGPoint(x: 385, y: 215)
        pan.touchesMoved([swipeTouch], with: event)
        XCTAssertEqual(pan.state, .began)
        let lockedDrag = pan.drag
        XCTAssertEqual(lockedDrag?.kind, .seek)
        XCTAssertEqual(lockedDrag?.base, CGPoint(x: 10, y: 15))
        XCTAssertTrue(pan.shouldBlockTap)
        XCTAssertFalse(coordinator.gestureRecognizerShouldBegin(tap))
        XCTAssertFalse(coordinator.gestureRecognizerShouldBegin(doubleTap))

        swipeTouch.mockLocationInWindow = CGPoint(x: 440, y: 310)
        pan.touchesMoved([swipeTouch], with: event)
        XCTAssertEqual(pan.state, .changed)
        XCTAssertEqual(pan.totalTranslation(in: surfaceView).x, 80, accuracy: 0.01)
        XCTAssertEqual(pan.drag, lockedDrag, "A recognized drag keeps its direction and start offset")

        pan.touchesEnded([swipeTouch], with: event)
        XCTAssertEqual(pan.state, .ended)

        // A flick crossing the threshold on lift still delivers one complete drag.
        pan = attachLandscapePan(to: surfaceView, coordinator: coordinator)
        deliveredEvents.removeAll()
        let flickTouch = SyntheticTouch(location: CGPoint(x: 400, y: 200))
        pan.touchesBegan([flickTouch], with: event)
        flickTouch.mockLocationInWindow = CGPoint(x: 432, y: 201)
        pan.touchesEnded([flickTouch], with: event)
        XCTAssertEqual(pan.state, .ended)
        coordinator.pan(pan)
        XCTAssertEqual(deliveredEvents.map(\.state), [.began, .ended])
        XCTAssertEqual(deliveredEvents.first?.drag.kind, .seek)
        XCTAssertEqual(deliveredEvents.last?.drag, deliveredEvents.first?.drag)
        XCTAssertEqual(deliveredEvents.first?.drag.base.x, 10)
        XCTAssertEqual(deliveredEvents.last?.translation.x ?? 0, 32, accuracy: 0.01)
        XCTAssertFalse(coordinator.gestureRecognizerShouldBegin(tap), "Fast flick must suppress tap on the same touch")
        pan.reset()
        XCTAssertTrue(coordinator.gestureRecognizerShouldBegin(doubleTap), "A finished flick must leave the next double tap eligible")

        // 4. Simultaneous pan + longPress delegate pairing works with direct UIGestureRecognizer subclass
        XCTAssertTrue(coordinator.gestureRecognizer(pan, shouldRecognizeSimultaneouslyWith: longPress))
        XCTAssertTrue(coordinator.gestureRecognizer(longPress, shouldRecognizeSimultaneouslyWith: pan))
        XCTAssertFalse(coordinator.gestureRecognizer(pan, shouldRecognizeSimultaneouslyWith: tap))
    }

    func testLandscapeBezelPalmRejectionAndSideEdgeHorizontalSeek() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 852, height: 393))
        let surfaceView = UIView(frame: window.bounds)
        window.addSubview(surfaceView)

        let surface = PlaybackGestureSurface(
            status: "",
            pinchEnabled: true,
            onTap: {},
            onBoost: { _ in },
            onPan: { _ in }
        )
        let coordinator = surface.makeCoordinator()
        var pan = attachLandscapePan(to: surfaceView, coordinator: coordinator)
        let pinch = UIPinchGestureRecognizer()
        let longPress = UILongPressGestureRecognizer()
        coordinator.pinchRecognizer = pinch
        coordinator.longPressRecognizer = longPress

        let event = UIEvent()

        // Resting palm on left bezel, then thumb swipes in center -> seamless handoff, never fails pan
        let palmTouch = SyntheticTouch(location: CGPoint(x: 10, y: 210))
        let thumbTouch = SyntheticTouch(location: CGPoint(x: 420, y: 210))
        pan.touchesBegan([palmTouch], with: event)
        pan.touchesBegan([thumbTouch], with: event)
        XCTAssertEqual(pan.state, .possible)
        XCTAssertTrue(pan.trackedTouch === thumbTouch)

        // Palm jiggles slightly -> ignored, thumb swipe begins cleanly
        palmTouch.mockLocationInWindow = CGPoint(x: 14, y: 215)
        pan.touchesMoved([palmTouch], with: event)
        XCTAssertEqual(pan.state, .possible)

        thumbTouch.mockLocationInWindow = CGPoint(x: 445, y: 211)
        pan.touchesMoved([thumbTouch], with: event)
        XCTAssertEqual(pan.state, .began)
        XCTAssertEqual(pan.totalTranslation(in: surfaceView).x, 25, accuracy: 0.01)

        // Palm lifts mid-swipe -> does NOT end thumb's active pan
        pan.touchesEnded([palmTouch], with: event)
        XCTAssertEqual(pan.state, .began)

        pan.touchesEnded([thumbTouch], with: event)
        XCTAssertEqual(pan.state, .ended)

        // Genuine two-finger touch in main content area still yields to pinch
        pan = attachLandscapePan(to: surfaceView, coordinator: coordinator)
        let finger1 = SyntheticTouch(location: CGPoint(x: 320, y: 200))
        let finger2 = SyntheticTouch(location: CGPoint(x: 520, y: 200))
        pan.touchesBegan([finger1], with: event)
        pan.touchesBegan([finger2], with: event)
        // UIKit may reset the failed state immediately when no touches came through its dispatcher.
        XCTAssertNil(pan.trackedTouch, "A second main-area touch must release the first for pinch")
        finger1.mockLocationInWindow = CGPoint(x: 290, y: 200)
        finger2.mockLocationInWindow = CGPoint(x: 550, y: 200)
        pan.touchesMoved([finger1, finger2], with: event)
        XCTAssertNil(pan.drag, "Moving the two fingers apart must not start a seek")

        // Pinch and long-press reject landscape bezel touches so resting palms cannot hijack seek
        XCTAssertFalse(coordinator.shouldReceiveTouch(for: pinch, at: CGPoint(x: 20, y: 200), windowBounds: window.bounds))
        XCTAssertFalse(coordinator.shouldReceiveTouch(for: pinch, at: CGPoint(x: 80, y: 380), windowBounds: window.bounds))
        XCTAssertTrue(coordinator.shouldReceiveTouch(for: pinch, at: CGPoint(x: 400, y: 200), windowBounds: window.bounds))
        XCTAssertFalse(coordinator.shouldReceiveTouch(for: longPress, at: CGPoint(x: 18, y: 200), windowBounds: window.bounds))
        XCTAssertFalse(coordinator.shouldReceiveTouch(for: longPress, at: CGPoint(x: 200, y: 385), windowBounds: window.bounds))
        XCTAssertTrue(coordinator.shouldReceiveTouch(for: longPress, at: CGPoint(x: 400, y: 200), windowBounds: window.bounds))

        pan = attachLandscapePan(to: surfaceView, coordinator: coordinator)
        let edgeTap = SyntheticTouch(location: CGPoint(x: 10, y: 200))
        pan.touchesBegan([edgeTap], with: event)
        edgeTap.mockLocationInWindow = CGPoint(x: 22, y: 202)
        pan.touchesMoved([edgeTap], with: event)
        XCTAssertEqual(pan.state, .possible)
        XCTAssertFalse(pan.shouldBlockTap)
        pan.touchesEnded([edgeTap], with: event)
        XCTAssertEqual(pan.state, .possible)
        XCTAssertFalse(pan.shouldBlockTap)

        let edgeSwipe = SyntheticTouch(location: CGPoint(x: 10, y: 200))
        pan.touchesBegan([edgeSwipe], with: event)
        edgeSwipe.mockLocationInWindow = CGPoint(x: 40, y: 204)
        pan.touchesMoved([edgeSwipe], with: event)
        XCTAssertEqual(pan.state, .began)
        XCTAssertTrue(pan.shouldBlockTap)
        pan.touchesEnded([edgeSwipe], with: event)
    }

    private func attachLandscapePan(
        to view: UIView,
        coordinator: PlaybackGestureSurface.Coordinator
    ) -> PlaybackPanGestureRecognizer {
        // Synthetic touch calls bypass UIKit's return to .possible between completed sequences.
        if let previous = coordinator.panRecognizer {
            view.removeGestureRecognizer(previous)
        }
        let pan = PlaybackPanGestureRecognizer()
        pan.configurationAt = { _, _ in
            PlaybackPanConfiguration(isLandscape: true, horizontalSeekEnabled: true, verticalAction: .brightness)
        }
        coordinator.panRecognizer = pan
        view.addGestureRecognizer(pan)
        return pan
    }
}
