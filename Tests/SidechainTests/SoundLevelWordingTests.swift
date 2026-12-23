import XCTest

@testable import SidechainEngine

/// What the app says about the music's level, when the lights may hold still, and when the engine
/// hears about silence.
final class SoundLevelWordingTests: XCTestCase {
    // MARK: When the lights may hold still

    func testTheLightsHoldStillOnlyWithTheSwitchOnWhileListenRunsAndTheEditorIsClosed() {
        XCTAssertTrue(StillInSilence.allowed(switchOn: true, beatSource: .audio, listening: true, editing: false))
        XCTAssertFalse(StillInSilence.allowed(switchOn: false, beatSource: .audio, listening: true, editing: false), "the user's switch")
        XCTAssertFalse(StillInSilence.allowed(switchOn: true, beatSource: .audio, listening: false, editing: false), "Listen not running")
        XCTAssertFalse(StillInSilence.allowed(switchOn: true, beatSource: .audio, listening: true, editing: true), "scene editor open")
    }

    func testNoOtherBeatSourceHoldsTheLightsStill() {
        for source in BeatSource.allCases where source != .audio {
            XCTAssertFalse(
                StillInSilence.allowed(switchOn: true, beatSource: source, listening: true, editing: false), "\(source)")
        }
        XCTAssertFalse(StillInSilence.allowed(switchOn: true, beatSource: .rekordbox, listening: true, editing: false), "rekordbox")
    }

    // MARK: Silence reaches the engine only when it begins or ends

    func testSilenceIsReportedOnlyWhenItChanges() {
        var edges = SilenceEdges()
        XCTAssertFalse(edges.silent, "the engine starts without silence")
        XCTAssertNil(edges.take(false), "sound from the start: nothing to say")
        XCTAssertEqual(edges.take(true), true)
        for _ in 0..<500 { XCTAssertNil(edges.take(true), "a long silence is said once") }
        XCTAssertEqual(edges.take(false), false)
        for _ in 0..<500 { XCTAssertNil(edges.take(false)) }
        XCTAssertEqual(edges.take(true), true)
        XCTAssertTrue(edges.silent)
    }

    func testAListenerThatOpensInSilenceSaysSoAtOnce() {
        var edges = SilenceEdges()
        XCTAssertEqual(edges.take(true), true)
    }

    func testClosingEndsASilenceAndSaysNothingOtherwise() {
        var edges = SilenceEdges()
        XCTAssertNil(edges.close(), "nothing was reported")
        XCTAssertEqual(edges.take(true), true)
        XCTAssertEqual(edges.close(), false, "the lights must not stay still after listening stops")
        XCTAssertFalse(edges.silent)
        XCTAssertNil(edges.close(), "said once")
        XCTAssertNil(edges.take(false))
    }

    // MARK: The line next to the meter

    func testMusicReadsAsPercentAndThePartOfTheTrack() {
        XCTAssertEqual(SoundLevelStatus(hearing: true, still: true, meter: 0.62, level: .medium), .music(percent: 62, level: .medium))
        XCTAssertEqual(SoundLevelStatus.music(percent: 62, level: .medium).label, "62 % · Build")
        XCTAssertEqual(SoundLevelStatus(hearing: true, still: false, meter: 0.2, level: .quiet).label, "20 % · Breakdown")
        XCTAssertEqual(SoundLevelStatus(hearing: true, still: false, meter: 0.914, level: .loud).label, "91 % · Drop")
    }

    func testSilenceReadsStillOnlyWhileTheLightsAreHeld() {
        XCTAssertEqual(SoundLevelStatus(hearing: false, still: true, meter: 0.8, level: .loud), .noSound(still: true))
        XCTAssertEqual(SoundLevelStatus.noSound(still: true).label, "Still · no sound")
        XCTAssertEqual(SoundLevelStatus(hearing: false, still: false, meter: 0.8, level: .loud), .noSound(still: false))
        XCTAssertEqual(SoundLevelStatus.noSound(still: false).label, "No sound")
    }

    func testOnlyMusicHasALevelToHighlight() {
        XCTAssertEqual(SoundLevelStatus.music(percent: 90, level: .loud).level, .loud)
        XCTAssertNil(SoundLevelStatus.noSound(still: true).level)
        XCTAssertNil(SoundLevelStatus.noSound(still: false).level)
    }

    func testTheMeterIsLimitedAndSurvivesBadNumbers() {
        XCTAssertEqual(SoundLevelWording.percent(0), 0)
        XCTAssertEqual(SoundLevelWording.percent(1), 100)
        XCTAssertEqual(SoundLevelWording.percent(0.806), 81)
        XCTAssertEqual(SoundLevelWording.percent(-3), 0)
        XCTAssertEqual(SoundLevelWording.percent(7), 100)
        XCTAssertEqual(SoundLevelWording.percent(.nan), 0)
        XCTAssertEqual(SoundLevelWording.percent(.infinity), 0)
        XCTAssertEqual(SoundLevelStatus(hearing: true, still: false, meter: .nan, level: .quiet).label, "0 % · Breakdown")
    }

    // MARK: A threshold in percent and in decibels

    func testAThresholdReadsInPercentAndDecibels() {
        XCTAssertEqual(SoundLevelWording.threshold(0.80), "80 % · −6 dB")
        XCTAssertEqual(SoundLevelWording.threshold(0.63), "63 % · −11 dB")
        XCTAssertEqual(SoundLevelWording.threshold(0.5), "50 % · −15 dB")
        XCTAssertEqual(SoundLevelWording.threshold(0.05), "5 % · −29 dB", "−28.5 rounds away from zero")
        XCTAssertEqual(SoundLevelWording.threshold(0.95), "95 % · −2 dB", "−1.5 rounds away from zero")
    }

    func testFullScaleIsZeroDecibelsWithoutASign() {
        XCTAssertEqual(SoundLevelWording.threshold(1), "100 % · 0 dB")
        XCTAssertEqual(SoundLevelWording.threshold(0.99), "99 % · 0 dB", "−0.3 dB rounds to zero, never to −0")
        XCTAssertEqual(SoundLevelWording.threshold(.nan), "0 % · −30 dB")
    }

    func testTheDefaultThresholdsReadAsTheDesignSaysThem() {
        let thresholds = AutoThresholds()
        XCTAssertEqual(SoundLevelWording.threshold(thresholds.medium), "63 % · −11 dB")
        XCTAssertEqual(SoundLevelWording.threshold(thresholds.drop), "80 % · −6 dB")
    }
}
