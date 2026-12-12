import XCTest
@testable import HPlayer

@MainActor
final class PlaybackHDRTests: XCTestCase {
    func testAutomaticOutputRequiresAnHDRDisplay() {
        var hdr = PlaybackHDR(automatic: true, displaySupportsHDR: false)
        XCTAssertEqual(hdr.targetTRC, "srgb")
        hdr.displaySupportsHDR = true
        XCTAssertEqual(hdr.targetTRC, "auto")
        hdr.automatic = false
        XCTAssertEqual(hdr.targetTRC, "srgb")
    }

    func testSourceTransferTakesPriorityOverPeakAndOutput() {
        var hdr = PlaybackHDR(displaySupportsHDR: true)
        for gamma in ["pq", "hlg"] {
            hdr.sourceGamma = gamma
            hdr.signalPeak = 1
            XCTAssertTrue(hdr.isHDRSource)
            hdr.outputGamma = nil
            XCTAssertEqual(hdr.badge(inPictureInPicture: false), "HDR 片源")
            hdr.outputGamma = gamma
            XCTAssertEqual(hdr.badge(inPictureInPicture: false), "HDR")
            XCTAssertEqual(hdr.badge(inPictureInPicture: true), "HDR → SDR")
            hdr.outputGamma = "srgb"
            XCTAssertEqual(hdr.badge(inPictureInPicture: false), "HDR → SDR")
        }
        hdr.sourceGamma = "bt.1886"
        hdr.signalPeak = 4.9
        XCTAssertFalse(hdr.isHDRSource)
        XCTAssertNil(hdr.badge(inPictureInPicture: false))
        hdr.sourceGamma = nil
        XCTAssertTrue(hdr.isHDRSource)
        for invalid in [0, 1, -1, Double.infinity, Double.nan] {
            hdr.signalPeak = invalid
            XCTAssertFalse(hdr.isHDRSource)
        }
    }

    func testPreferenceAndEngineDefaultsSurviveRecreation() {
        let defaults = UserDefaults.standard
        let key = PlaybackHDR.preferenceKey
        let saved = defaults.object(forKey: key)
        defer { defaults.set(saved, forKey: key) }
        defaults.removeObject(forKey: key)

        let first = PlaybackController()
        XCTAssertTrue(first.hdr.automatic)
        first.setAutomaticHDR(false)
        let second = PlaybackController()
        XCTAssertFalse(second.hdr.automatic)
        let options = Dictionary(uniqueKeysWithValues: second.engineOptionsForTesting)
        XCTAssertEqual(options["target-colorspace-hint"], "yes")
        XCTAssertEqual(options["target-colorspace-hint-mode"], "target")
        XCTAssertEqual(options["target-trc"], "srgb")
        second.setAutomaticHDR(true)
        let third = PlaybackController()
        XCTAssertTrue(third.hdr.automatic)
        XCTAssertEqual(third.hdr.targetTRC, third.hdr.displaySupportsHDR ? "auto" : "srgb")
    }

    func testQualitySwitchClearsStaleHDRWhileKeepingPosition() throws {
        let player = PlaybackController()
        let url = try XCTUnwrap(URL(string: "https://example.com/original.mp4"))
        player.open(url, autoRecover: false)
        player.receiveEventForTesting(.fileLoaded)
        player.receiveEventForTesting(.playbackRestart)
        player.receiveEventForTesting(.property("time-pos", .double(23)))
        player.receiveEventForTesting(.property("video-params/h", .int(2160)))
        player.receiveEventForTesting(.property("video-params/gamma", .string("pq")))
        player.receiveEventForTesting(.property("video-params/sig-peak", .double(4.9)))
        player.receiveEventForTesting(.property("video-target-params/gamma", .string("gamma2.2")))
        XCTAssertEqual(player.videoBadges, ["4K", "HDR"])
        XCTAssertEqual(player.hdr.badge(inPictureInPicture: false), "HDR → SDR")

        let sdr = try XCTUnwrap(URL(string: "https://example.com/hd.mp4"))
        player.open(sdr, preservingPosition: true, autoRecover: false)
        XCTAssertEqual(player.currentTime, 23, accuracy: 0.01)
        XCTAssertFalse(player.videoBadges.contains("HDR"))
        XCTAssertNil(player.hdr.outputGamma)
        player.receiveEventForTesting(.property("video-params/h", .int(1080)))
        player.receiveEventForTesting(.property("video-params/gamma", .string("bt.1886")))
        XCTAssertEqual(player.videoBadges, ["1080P"])
        player.receiveEventForTesting(.property("video-params/gamma", .string("hlg")))
        XCTAssertTrue(player.videoBadges.contains("HDR"))
        player.receiveEventForTesting(.property("video-params/gamma", .none))
        XCTAssertFalse(player.videoBadges.contains("HDR"))
    }
}
