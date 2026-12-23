import XCTest
@testable import SidechainCore
@testable import SidechainEngine

extension SoundReading {
    /// A reading for the Auto tests: `level` on the meter (0…1 over −30…0 dBFS), with the bass 3 dB
    /// under the loudness (a kick or a bass line) or 20 dB under it (no bass).
    static func meter(_ level: Double, bass: Bool = true, silent: Bool = false) -> SoundReading {
        let loudness = SoundReading.decibels(level: level)
        return SoundReading(loudness: loudness, bass: loudness - (bass ? 3 : 20), silent: silent)
    }
}

/// Auto: the true loudness of the music, and whether it has bass, pick one of three levels.
final class AutoScenesTests: XCTestCase {
    /// One automatic change: the level asked for and the beat it was asked on.
    private struct Change: Equatable {
        var level: AutoLevel
        var beat: Double
    }

    /// Feeds one reading every tenth of a beat from `start` up to (not including) `end`.
    @discardableResult
    private func feed(
        _ auto: inout AutoScenes, _ sound: SoundReading, from start: Double, to end: Double, active: Bool = true
    ) -> [Change] {
        var changes: [Change] = []
        let steps = Int(((end - start) * 10).rounded())
        for step in 0..<steps {
            let beat = start + Double(step) / 10
            if let level = auto.update(sound: sound, beat: beat, active: active) { changes.append(Change(level: level, beat: beat)) }
        }
        return changes
    }

    /// Feeds music at `level` on the meter, with bass unless `bass` is false.
    @discardableResult
    private func feed(
        _ auto: inout AutoScenes, level: Double, bass: Bool = true, from start: Double, to end: Double, active: Bool = true
    ) -> [Change] {
        feed(&auto, .meter(level, bass: bass), from: start, to: end, active: active)
    }

    private func loud() -> AutoScenes {
        var auto = AutoScenes()
        auto.reset(to: .meter(0.9))
        XCTAssertEqual(auto.level, .loud)
        return auto
    }

    // MARK: Thresholds

    func testThresholdsAreTheOnesOfTheDesign() {
        let thresholds = AutoThresholds()
        XCTAssertEqual(thresholds.medium, 0.63)
        XCTAssertEqual(thresholds.drop, 0.80)
        XCTAssertEqual(thresholds.leaveLoud, 0.73, "Drop ends 2 dB under its start")
        XCTAssertEqual(thresholds.leaveMedium, 0.53, "Build ends 3 dB under its start")
        XCTAssertEqual(AutoThresholds.minimumGap, 0.03)
        XCTAssertEqual(AutoThresholds.range, 0.05...0.95)
        XCTAssertEqual(AutoThresholds.lowestFall, 0.02)
        XCTAssertEqual(AutoScenes().thresholds, thresholds)
        XCTAssertEqual(AutoScenes.holdBeats, 2)
        XCTAssertEqual(AutoScenes.leaveLoudBeats, 1)
        XCTAssertEqual(AutoScenes.minimumBeatsBetweenChanges, 8)
    }

    /// The meter is the slider: a press takes the nearer marker, and moving one pushes the other
    /// along by the same rules as before.
    func testAPressOnTheMeterTakesTheNearerMarkerAndMovesIt() {
        var thresholds = AutoThresholds(medium: 0.60, drop: 0.80)
        XCTAssertEqual(thresholds.value(of: .medium), 0.60)
        XCTAssertEqual(thresholds.value(of: .drop), 0.80)
        XCTAssertEqual(thresholds.marker(nearest: 0.10), .medium)
        XCTAssertEqual(thresholds.marker(nearest: 0.69), .medium)
        XCTAssertEqual(thresholds.marker(nearest: 0.70), .medium, "exactly between the two: the build marker")
        XCTAssertEqual(thresholds.marker(nearest: 0.71), .drop)
        XCTAssertEqual(thresholds.marker(nearest: 1.00), .drop)

        thresholds.set(.medium, to: 0.50)
        XCTAssertEqual(thresholds, AutoThresholds(medium: 0.50, drop: 0.80))
        thresholds.set(.drop, to: 0.90)
        XCTAssertEqual(thresholds, AutoThresholds(medium: 0.50, drop: 0.90))
        // A marker dragged past the other pushes it along, the gap kept.
        thresholds.set(.medium, to: 0.92)
        XCTAssertEqual(thresholds.medium, 0.92, accuracy: 1e-9)
        XCTAssertEqual(thresholds.drop, 0.95, accuracy: 1e-9)
        thresholds.set(.drop, to: 0.20)
        XCTAssertEqual(thresholds.drop, 0.20, accuracy: 1e-9)
        XCTAssertEqual(thresholds.medium, 0.17, accuracy: 1e-9)
        // Off the ends of the meter: limited to the range.
        thresholds.set(.drop, to: 2)
        XCTAssertEqual(thresholds.drop, AutoThresholds.range.upperBound, accuracy: 1e-9)
        thresholds.set(.medium, to: -1)
        XCTAssertEqual(thresholds.medium, AutoThresholds.range.lowerBound, accuracy: 1e-9)
    }

    func testTheThresholdsAreOnTheMeterOfTheTrueLoudness() {
        // 0 % = −30 dBFS, 100 % = full scale, linear in decibels.
        let thresholds = AutoThresholds()
        XCTAssertEqual(SoundReading.decibels(level: thresholds.drop), -6, accuracy: 1e-9)
        XCTAssertEqual(SoundReading.decibels(level: thresholds.medium), -11.1, accuracy: 1e-9)
        XCTAssertEqual(SoundReading.decibels(level: thresholds.leaveLoud), -8.1, accuracy: 1e-9)
        XCTAssertEqual(SoundReading.decibels(level: thresholds.leaveMedium), -14.1, accuracy: 1e-9)
    }

    func testTheLevelOfAReadingGoingUp() {
        let t = AutoThresholds()
        XCTAssertEqual(t.level(for: 0.62, bassPresent: true, from: .quiet), .quiet)
        XCTAssertEqual(t.level(for: 0.63, bassPresent: true, from: .quiet), .medium)
        XCTAssertEqual(t.level(for: 0.63, bassPresent: false, from: .quiet), .medium, "a build needs no bass")
        XCTAssertEqual(t.level(for: 0.79, bassPresent: true, from: .quiet), .medium)
        XCTAssertEqual(t.level(for: 0.80, bassPresent: true, from: .quiet), .loud)
        XCTAssertEqual(t.level(for: 0.80, bassPresent: true, from: .medium), .loud)
        XCTAssertEqual(t.level(for: 1, bassPresent: true, from: .quiet), .loud)
    }

    func testLoudWithoutBassIsMedium() {
        let t = AutoThresholds()
        XCTAssertEqual(t.level(for: 0.95, bassPresent: false, from: .quiet), .medium, "a loud build is not a drop")
        XCTAssertEqual(t.level(for: 0.95, bassPresent: false, from: .medium), .medium)
        XCTAssertEqual(t.level(for: 0.95, bassPresent: false, from: .loud), .medium, "the bass was killed")
        XCTAssertEqual(t.level(for: 0.75, bassPresent: false, from: .loud), .medium)
        XCTAssertEqual(t.level(for: 0.40, bassPresent: false, from: .loud), .quiet)
    }

    func testTheLevelOfAReadingGoingDown() {
        let t = AutoThresholds()
        XCTAssertEqual(t.level(for: 0.73, bassPresent: true, from: .loud), .loud, "the way down is lower than the way up")
        XCTAssertEqual(t.level(for: 0.72, bassPresent: true, from: .loud), .medium)
        XCTAssertEqual(t.level(for: 0.53, bassPresent: true, from: .loud), .medium)
        XCTAssertEqual(t.level(for: 0.52, bassPresent: true, from: .loud), .quiet, "a breakdown after a drop: no stop at medium")
        XCTAssertEqual(t.level(for: 0.53, bassPresent: true, from: .medium), .medium)
        XCTAssertEqual(t.level(for: 0.52, bassPresent: true, from: .medium), .quiet)
        XCTAssertEqual(t.level(for: 0.62, bassPresent: true, from: .quiet), .quiet, "from quiet the same reading is quiet")
    }

    func testStartsQuietAndStaysQuietBelowTheBuildThreshold() {
        var auto = AutoScenes()
        XCTAssertEqual(auto.level, .quiet)
        XCTAssertEqual(feed(&auto, level: 0.6, from: 0, to: 64), [])
        XCTAssertEqual(auto.level, .quiet)
    }

    func testGoesUpToMediumAtTheBuildThreshold() {
        var auto = AutoScenes()
        let changes = feed(&auto, level: 0.64, from: 0, to: 16)
        XCTAssertEqual(changes.map(\.level), [.medium])
        XCTAssertEqual(auto.level, .medium)
    }

    func testGoesUpToLoudAtTheDropThresholdFromQuietAndFromMedium() {
        var fromQuiet = AutoScenes()
        XCTAssertNil(fromQuiet.update(sound: .meter(0.78), beat: 0, active: true))
        XCTAssertEqual(fromQuiet.update(sound: .meter(0.82), beat: 0.1, active: true), .loud)
        XCTAssertEqual(fromQuiet.level, .loud)

        var fromMedium = AutoScenes()
        fromMedium.reset(to: .meter(0.7))
        XCTAssertEqual(fromMedium.level, .medium)
        XCTAssertEqual(fromMedium.update(sound: .meter(0.9), beat: 0, active: true), .loud)
    }

    func testMediumHoldsDownToItsFallingThresholdAndThenGoesQuiet() {
        var auto = AutoScenes()
        auto.reset(to: .meter(0.7))
        XCTAssertEqual(feed(&auto, level: 0.55, from: 0, to: 64), [], "0.55 is still medium: the way down is lower than the way up")
        XCTAssertEqual(feed(&auto, level: 0.5, from: 64, to: 80).map(\.level), [.quiet])
    }

    func testLoudHoldsDownToItsFallingThresholdThenGoesToMediumOrStraightToQuiet() {
        var auto = loud()
        XCTAssertEqual(feed(&auto, level: 0.75, from: 0, to: 64), [], "0.75 is still loud")
        XCTAssertEqual(feed(&auto, level: 0.7, from: 64, to: 80).map(\.level), [.medium])

        var sudden = loud()
        XCTAssertEqual(feed(&sudden, level: 0.3, from: 0, to: 16).map(\.level), [.quiet], "a breakdown after a drop: no stop at medium")
    }

    // MARK: Bass

    func testALoudBuildWithoutBassPlaysMediumAndTheBassStartsTheDrop() {
        var auto = AutoScenes()
        XCTAssertEqual(feed(&auto, level: 0.9, bass: false, from: 0, to: 16), [Change(level: .medium, beat: 2)])
        XCTAssertEqual(feed(&auto, level: 0.9, bass: false, from: 16, to: 64), [], "however long it lasts")
        XCTAssertEqual(auto.update(sound: .meter(0.9), beat: 64, active: true), .loud, "the kick is back: at once")
    }

    func testKillingTheBassInADropPlaysMediumAfterOneBeat() {
        var auto = loud()
        XCTAssertEqual(feed(&auto, level: 0.9, bass: false, from: 0, to: 4), [Change(level: .medium, beat: 1)])
        XCTAssertEqual(auto.update(sound: .meter(0.9), beat: 4, active: true), .loud, "the bass back is the drop again, at once")
    }

    func testBassThatHoversAroundItsLimitKeepsItsAnswer() {
        // −6 dBFS is loud enough for a drop. The bass counts from 8 dB under the loudness and,
        // once it counts, down to 11 dB under it.
        func sound(bassUnder: Double) -> SoundReading { SoundReading(loudness: -4, bass: -4 - bassUnder, silent: false) }
        var auto = AutoScenes()
        XCTAssertNil(auto.update(sound: sound(bassUnder: 10), beat: 0, active: true), "10 dB under: not bass yet")
        XCTAssertFalse(auto.bassPresent)
        XCTAssertEqual(auto.update(sound: sound(bassUnder: 7), beat: 0.1, active: true), .loud)
        XCTAssertTrue(auto.bassPresent)
        XCTAssertEqual(feed(&auto, sound(bassUnder: 10), from: 1, to: 32), [], "10 dB under still counts once it was there")
        XCTAssertTrue(auto.bassPresent)
        XCTAssertEqual(feed(&auto, sound(bassUnder: 12), from: 32, to: 40), [Change(level: .medium, beat: 33)])
        XCTAssertFalse(auto.bassPresent)
        XCTAssertEqual(feed(&auto, sound(bassUnder: 10), from: 40, to: 64), [], "and has to come back to 8 dB to count again")
    }

    // MARK: Thresholds the user moved

    func testMovedThresholdsDecideTheLevels() {
        var auto = AutoScenes(thresholds: AutoThresholds(medium: 0.4, drop: 0.9))
        XCTAssertEqual(feed(&auto, level: 0.35, from: 0, to: 16), [])
        XCTAssertEqual(feed(&auto, level: 0.45, from: 16, to: 32).map(\.level), [.medium], "0.45 was quiet with the defaults")
        XCTAssertNil(auto.update(sound: .meter(0.87), beat: 32, active: true), "0.87 was a drop with the defaults")
        XCTAssertEqual(auto.update(sound: .meter(0.92), beat: 32.1, active: true), .loud)
        XCTAssertEqual(feed(&auto, level: 0.85, from: 33, to: 64), [], "loud holds down to 0.9 − 0.07")
        XCTAssertEqual(feed(&auto, level: 0.8, from: 64, to: 80).map(\.level), [.medium])
        XCTAssertEqual(feed(&auto, level: 0.33, from: 80, to: 100), [], "medium holds down to 0.4 − 0.10")
        XCTAssertEqual(feed(&auto, level: 0.27, from: 100, to: 120).map(\.level), [.quiet])
    }

    func testThresholdsMovedWhileRunningJudgeTheNextReadings() {
        var auto = AutoScenes()
        XCTAssertEqual(feed(&auto, level: 0.75, from: 0, to: 4).map(\.level), [.medium])
        auto.thresholds.setDrop(0.7)
        XCTAssertEqual(auto.level, .medium, "moving a threshold changes nothing by itself")
        XCTAssertEqual(auto.update(sound: .meter(0.75), beat: 4, active: true), .loud)
        auto.reset(to: .meter(0.66))
        XCTAssertEqual(auto.level, .medium, "reset uses the moved thresholds too")
    }

    func testTheFallingThresholdsFollowTheRisingOnes() {
        let moved = AutoThresholds(medium: 0.45, drop: 0.90)
        XCTAssertEqual(moved.leaveMedium, 0.35)
        XCTAssertEqual(moved.leaveLoud, 0.83)
    }

    func testTheFallingThresholdsAtTheExtremes() {
        let lowest = AutoThresholds(medium: 0.05, drop: 0.08)
        XCTAssertEqual(lowest.leaveMedium, 0.02, "never below 0.02, so the bottom of the meter always ends a level")
        XCTAssertEqual(lowest.leaveLoud, 0.02)
        XCTAssertEqual(lowest.level(for: 0.03, bassPresent: true, from: .loud), .loud)
        XCTAssertEqual(lowest.level(for: 0.01, bassPresent: true, from: .loud), .quiet, "both fall together: no stop at medium")
        XCTAssertEqual(lowest.level(for: 0.01, bassPresent: true, from: .medium), .quiet)

        let highest = AutoThresholds(medium: 0.92, drop: 0.95)
        XCTAssertEqual(highest.leaveMedium, 0.82)
        XCTAssertEqual(highest.leaveLoud, 0.88)

        // Every position of the two sliders: each level ends below where it begins, and loud
        // never ends below where medium ends.
        for m in 5...95 {
            for d in 5...95 {
                let t = AutoThresholds(medium: Double(m) / 100, drop: Double(d) / 100)
                XCTAssertLessThan(t.leaveMedium, t.medium, "\(t)")
                XCTAssertLessThan(t.leaveLoud, t.drop, "\(t)")
                XCTAssertGreaterThanOrEqual(t.leaveMedium, 0.02, "\(t)")
                XCTAssertGreaterThanOrEqual(t.leaveLoud, t.leaveMedium, "\(t)")
                XCTAssertGreaterThanOrEqual(t.drop, t.medium + 0.03 - 1e-9, "\(t)")
            }
        }
    }

    func testThresholdsAreLimitedAndKeepTheirDistance() {
        var t = AutoThresholds()
        t.setMedium(0.79)
        XCTAssertEqual(t.medium, 0.79)
        XCTAssertEqual(t.drop, 0.82, "Drop is pushed up to stay 0.03 above Build")
        t.setDrop(0.40)
        XCTAssertEqual(t.drop, 0.40)
        XCTAssertEqual(t.medium, 0.37, "Build is pushed down to stay 0.03 below Drop")
        t.setMedium(2)
        XCTAssertEqual(t.medium, 0.92, "the highest Build that leaves room for Drop")
        XCTAssertEqual(t.drop, 0.95)
        t.setDrop(-1)
        XCTAssertEqual(t.drop, 0.08, "the lowest Drop that leaves room for Build")
        XCTAssertEqual(t.medium, 0.05)
        t.setMedium(.nan)
        XCTAssertEqual(t.medium, 0.63, "not a number: the default")
        t.setDrop(.infinity)
        XCTAssertEqual(t.drop, 0.80)
        XCTAssertEqual(t, AutoThresholds())

        XCTAssertEqual(AutoThresholds(medium: 0.6, drop: 0.3).medium, 0.6, "Build as given…")
        XCTAssertEqual(AutoThresholds(medium: 0.6, drop: 0.3).drop, 0.63, "…and Drop raised above it")
    }

    func testThresholdsAreKeptToHundredths() {
        // A slider gives values that are not exact (63 × 0.01 = 0.6300000000000001): still the default.
        var t = AutoThresholds()
        t.setMedium(63 * 0.01)
        t.setDrop(16 * 0.05)
        XCTAssertEqual(t, AutoThresholds())
        t.setMedium(0.4049)
        XCTAssertEqual(t.medium, 0.40)
    }

    // MARK: Energy boost

    func testTheDriveGoesFromNothingAtBuildToFullAtDrop() {
        let t = AutoThresholds()
        XCTAssertEqual(t.drive(for: 0), 0)
        XCTAssertEqual(t.drive(for: 0.5), 0)
        XCTAssertEqual(t.drive(for: 0.63), 0)
        XCTAssertEqual(t.drive(for: 0.715), 0.5, accuracy: 1e-9)
        XCTAssertEqual(t.drive(for: 0.80), 1)
        XCTAssertEqual(t.drive(for: 1), 1)
        XCTAssertEqual(t.drive(for: 7), 1)
        XCTAssertEqual(t.drive(for: -1), 0)
        XCTAssertEqual(t.drive(for: .nan), 0, "not a number: no push")
        XCTAssertEqual(t.drive(for: .infinity), 0)

        let moved = AutoThresholds(medium: 0.2, drop: 0.6)
        XCTAssertEqual(moved.drive(for: 0.2), 0)
        XCTAssertEqual(moved.drive(for: 0.3), 0.25, accuracy: 1e-9)
        XCTAssertEqual(moved.drive(for: 0.6), 1)
        var last = 0.0
        for step in 0...100 {
            let drive = moved.drive(for: Double(step) / 100)
            XCTAssertGreaterThanOrEqual(drive, last, "never falls as the music gets louder")
            XCTAssertTrue((0...1).contains(drive))
            last = drive
        }
    }

    // MARK: Hold

    func testAChangeWaitsUntilTheNewLevelHasHeldForTwoBeats() {
        var auto = AutoScenes()
        let changes = feed(&auto, level: 0.7, from: 10, to: 20)
        XCTAssertEqual(changes, [Change(level: .medium, beat: 12)])
    }

    func testAHoldThatIsInterruptedStartsAgain() {
        var auto = AutoScenes()
        XCTAssertEqual(feed(&auto, level: 0.7, from: 0, to: 1.5), [])
        XCTAssertEqual(feed(&auto, level: 0.3, from: 1.5, to: 1.6), [], "back to quiet for one reading")
        let changes = feed(&auto, level: 0.7, from: 1.6, to: 8)
        XCTAssertEqual(changes.count, 1)
        XCTAssertEqual(changes.first?.level, .medium)
        XCTAssertEqual(changes.first?.beat ?? 0, 3.6, accuracy: 1e-9, "two beats after the level came back")
    }

    func testLeavingLoudWaitsOneBeat() {
        var auto = loud()
        let changes = feed(&auto, level: 0.7, from: 10, to: 20)
        XCTAssertEqual(changes, [Change(level: .medium, beat: 11)])
    }

    func testLeavingLoudForAnotherLevelStartsItsBeatAgain() {
        var auto = loud()
        XCTAssertEqual(feed(&auto, level: 0.7, from: 0, to: 0.5), [], "towards medium")
        let changes = feed(&auto, level: 0.3, from: 0.5, to: 8)
        XCTAssertEqual(changes.count, 1)
        XCTAssertEqual(changes.first?.level, .quiet)
        XCTAssertEqual(changes.first?.beat ?? 0, 1.5, accuracy: 1e-9, "quiet has to hold for its own beat")
    }

    func testADipShorterThanABeatDoesNotEndTheDrop() {
        var auto = loud()
        XCTAssertEqual(feed(&auto, level: 0.3, from: 0, to: 0.9), [])
        XCTAssertEqual(feed(&auto, level: 0.9, from: 0.9, to: 1), [], "the drop is back before the beat is over")
        XCTAssertEqual(feed(&auto, level: 0.3, from: 1, to: 1.9), [], "and the next dip counts from its own start")
        XCTAssertEqual(auto.level, .loud)
    }

    // MARK: Time between changes

    func testTheWayUpToBuildWaitsEightBeatsFromTheLastChange() {
        var auto = AutoScenes()
        XCTAssertEqual(feed(&auto, level: 0.7, from: 0, to: 3), [Change(level: .medium, beat: 2)])
        XCTAssertEqual(feed(&auto, level: 0.3, from: 3, to: 6), [Change(level: .quiet, beat: 5)])
        let changes = feed(&auto, level: 0.7, from: 6, to: 20)
        XCTAssertEqual(changes, [Change(level: .medium, beat: 13)], "held since beat 6, but the last change was on beat 5")
    }

    func testTheWayDownToBreakdownNeedsOnlyItsHold() {
        var auto = AutoScenes()
        XCTAssertEqual(feed(&auto, level: 0.7, from: 0, to: 3), [Change(level: .medium, beat: 2)])
        let changes = feed(&auto, level: 0.3, from: 3, to: 20)
        XCTAssertEqual(changes, [Change(level: .quiet, beat: 5)], "two beats after the music fell, one beat after the last change")
    }

    func testLeavingLoudDoesNotWaitForTheEightBeats() {
        var auto = AutoScenes()
        XCTAssertEqual(auto.update(sound: .meter(0.95), beat: 4, active: true), .loud)
        let changes = feed(&auto, level: 0.3, from: 4.1, to: 20)
        XCTAssertEqual(changes.count, 1)
        XCTAssertEqual(changes.first?.level, .quiet)
        XCTAssertEqual(changes.first?.beat ?? 0, 5.1, accuracy: 1e-9, "one beat after the music fell, right after the drop began")
    }

    func testTheEndOfADropPassesThroughBuildWithoutBeingKeptThere() {
        // A drop that ends falls through the medium zone on its way to the breakdown.
        var auto = loud()
        XCTAssertEqual(feed(&auto, level: 0.7, from: 0, to: 2), [Change(level: .medium, beat: 1)])
        XCTAssertEqual(feed(&auto, level: 0.3, from: 2, to: 8), [Change(level: .quiet, beat: 4)], "two beats after it fell further")
        // Back up to Build counts its eight beats from that last change.
        XCTAssertEqual(feed(&auto, level: 0.7, from: 8, to: 20), [Change(level: .medium, beat: 12)])
    }

    func testTheJumpToLoudIsImmediateAlsoRightAfterAnotherChange() {
        var auto = AutoScenes()
        XCTAssertEqual(feed(&auto, level: 0.7, from: 0, to: 2.5), [Change(level: .medium, beat: 2)])
        XCTAssertEqual(auto.update(sound: .meter(0.85), beat: 2.5, active: true), .loud, "the drop is never late")
        XCTAssertEqual(auto.level, .loud)
    }

    func testALevelThatIsAlreadyPlayingIsNotAskedForAgain() {
        var auto = AutoScenes()
        XCTAssertEqual(auto.update(sound: .meter(0.95), beat: 0, active: true), .loud)
        XCTAssertEqual(feed(&auto, level: 0.95, from: 0.1, to: 64), [])
    }

    // MARK: Active and silent

    func testInactiveInputNeverChangesTheLevel() {
        var auto = AutoScenes()
        XCTAssertEqual(feed(&auto, level: 0.95, from: 0, to: 64, active: false), [])
        XCTAssertEqual(auto.level, .quiet)
        auto.reset(to: .meter(0.9))
        XCTAssertEqual(feed(&auto, level: 0, from: 64, to: 128, active: false), [])
        XCTAssertEqual(auto.level, .loud)
    }

    func testSilenceNeverChangesTheLevel() {
        var auto = AutoScenes()
        XCTAssertEqual(feed(&auto, .meter(0.95, silent: true), from: 0, to: 64), [])
        XCTAssertEqual(auto.level, .quiet)
        auto.reset(to: .meter(0.9))
        XCTAssertEqual(feed(&auto, .meter(0.1, silent: true), from: 64, to: 128), [], "the music was cut: the level stays")
        XCTAssertEqual(feed(&auto, .none, from: 128, to: 192), [])
        XCTAssertEqual(auto.level, .loud)
        XCTAssertTrue(auto.bassPresent, "and so does what was known about the bass")
    }

    func testAHoldDoesNotCountWhileInactiveOrSilent() {
        var auto = AutoScenes()
        XCTAssertEqual(feed(&auto, level: 0.7, from: 0, to: 1.5), [])
        XCTAssertEqual(feed(&auto, level: 0.7, from: 1.5, to: 30, active: false), [])
        let changes = feed(&auto, level: 0.7, from: 30, to: 40)
        XCTAssertEqual(changes, [Change(level: .medium, beat: 32)], "two beats of music after it came back")

        var cut = loud()
        XCTAssertEqual(feed(&cut, level: 0.3, from: 0, to: 0.5), [])
        XCTAssertEqual(feed(&cut, .meter(0.3, silent: true), from: 0.5, to: 30), [])
        XCTAssertEqual(feed(&cut, level: 0.3, from: 30, to: 40), [Change(level: .quiet, beat: 31)], "one beat of music after the silence")
    }

    func testReadingsThatAreNotNumbersAreIgnored() {
        var auto = AutoScenes()
        XCTAssertNil(auto.update(sound: SoundReading(loudness: .nan, bass: -3, silent: false), beat: 0, active: true))
        XCTAssertNil(auto.update(sound: SoundReading(loudness: .infinity, bass: -3, silent: false), beat: 1, active: true))
        XCTAssertNil(auto.update(sound: SoundReading(loudness: -3, bass: .nan, silent: false), beat: 1.5, active: true))
        XCTAssertNil(auto.update(sound: .meter(0.9), beat: .nan, active: true))
        XCTAssertEqual(auto.level, .quiet)
        XCTAssertEqual(auto.update(sound: .meter(0.9), beat: 2, active: true), .loud)
    }

    // MARK: Reset

    func testResetGoesToTheLevelOfTheReading() {
        var auto = AutoScenes()
        auto.reset(to: .meter(0.4))
        XCTAssertEqual(auto.level, .quiet)
        auto.reset(to: .meter(0.64))
        XCTAssertEqual(auto.level, .medium)
        auto.reset(to: .meter(0.78))
        XCTAssertEqual(auto.level, .medium)
        auto.reset(to: .meter(0.82))
        XCTAssertEqual(auto.level, .loud)
        XCTAssertTrue(auto.bassPresent)
        auto.reset(to: .meter(0.75))
        XCTAssertEqual(auto.level, .medium, "reset has no memory: 0.75 is medium also after loud")
        auto.reset(to: .meter(0.9, bass: false))
        XCTAssertEqual(auto.level, .medium, "loud without bass is a build")
        XCTAssertFalse(auto.bassPresent)
        auto.reset(to: SoundReading(loudness: -4, bass: -14, silent: false))
        XCTAssertEqual(auto.level, .medium, "reset has no memory of the bass either: 10 dB under is not bass")
        auto.reset(to: SoundReading(loudness: .nan, bass: .nan, silent: false))
        XCTAssertEqual(auto.level, .quiet)
        auto.reset(to: .none)
        XCTAssertEqual(auto.level, .quiet)
    }

    func testResetForgetsTheHoldAndTheLastChange() {
        var auto = AutoScenes()
        XCTAssertEqual(feed(&auto, level: 0.7, from: 0, to: 2.1), [Change(level: .medium, beat: 2)])
        XCTAssertEqual(feed(&auto, level: 0.3, from: 2.1, to: 3.9), [])
        auto.reset(to: .meter(0.7))
        let changes = feed(&auto, level: 0.3, from: 3.9, to: 12)
        XCTAssertEqual(changes.count, 1)
        XCTAssertEqual(changes.first?.beat ?? 0, 5.9, accuracy: 1e-9, "a full hold after the reset, and no eight beats to wait")
    }

    // MARK: Beat jumps

    func testABeatThatJumpsBackNeverBringsAChangeForward() {
        var auto = AutoScenes()
        XCTAssertEqual(feed(&auto, level: 0.7, from: 100, to: 103), [Change(level: .medium, beat: 102)])
        XCTAssertEqual(feed(&auto, level: 0.3, from: 103, to: 106), [Change(level: .quiet, beat: 105)])
        // The timeline is put on another bar: the beat count starts again far below.
        let changes = feed(&auto, level: 0.7, from: 0, to: 20)
        XCTAssertEqual(changes, [Change(level: .medium, beat: 8)], "eight beats counted from the jump")
    }

    func testABeatThatJumpsBackDuringAHoldStartsTheHoldAgain() {
        var auto = loud()
        XCTAssertEqual(feed(&auto, level: 0.3, from: 100, to: 100.5), [])
        XCTAssertEqual(feed(&auto, level: 0.3, from: 0, to: 4), [Change(level: .quiet, beat: 1)])
    }

    // MARK: What the screen is told

    func testAReadingIsTakenWhenTheMeterMovesByAHundredth() {
        var heard = HeardSound()
        XCTAssertEqual(heard.sound, .none)
        XCTAssertFalse(heard.bassPresent)
        XCTAssertFalse(heard.take(.none), "nothing yet, and nothing new")

        let first = SoundReading.meter(0.5, bass: false)
        XCTAssertTrue(heard.take(first))
        XCTAssertEqual(heard.sound, first)
        XCTAssertFalse(heard.take(.meter(0.504, bass: false)), "less than a hundredth: a steady track redraws nothing")
        XCTAssertFalse(heard.take(.meter(0.496, bass: false)))
        XCTAssertEqual(heard.sound, first, "the reading kept is the one that was taken")
        let louder = SoundReading.meter(0.512, bass: false)
        XCTAssertTrue(heard.take(louder))
        XCTAssertEqual(heard.sound, louder)
        XCTAssertTrue(heard.take(.meter(0.5, bass: false)), "down by a hundredth counts too")
        // A slow rise is never further behind than a hundredth.
        var taken = 0
        for step in 0...1000 where heard.take(.meter(0.5 + Double(step) * 0.0003, bass: false)) {
            taken += 1
            XCTAssertLessThan(abs(heard.sound.level - (0.5 + Double(step) * 0.0003)), 1e-9)
        }
        XCTAssertEqual(Double(taken), 30, accuracy: 1, "0.30 of the meter in steps of a hundredth")
    }

    func testAReadingIsTakenWhenSilenceBeginsOrEnds() {
        var heard = HeardSound()
        XCTAssertTrue(heard.take(.meter(0.8)))
        let cut = SoundReading.meter(0.8, silent: true)
        XCTAssertTrue(heard.take(cut), "the music was cut: the meter holds, the silence is new")
        XCTAssertEqual(heard.sound, cut)
        XCTAssertFalse(heard.take(cut))
        XCTAssertTrue(heard.take(.meter(0.8)), "and back")
        XCTAssertFalse(heard.sound.silent)
    }

    func testTheBassIsOnlyJudgedWhileSomethingPlays() {
        var heard = HeardSound()
        XCTAssertFalse(heard.take(SoundReading(loudness: -120, bass: -120, silent: true)), "no sound yet: no bass either")
        XCTAssertFalse(heard.bassPresent)
        XCTAssertTrue(heard.take(.meter(0.8)))
        XCTAssertTrue(heard.bassPresent)
        XCTAssertTrue(heard.take(.meter(0.8, bass: false, silent: true)))
        XCTAssertTrue(heard.bassPresent, "what was known about the bass stays through the silence")
        XCTAssertTrue(heard.take(.meter(0.8, bass: false)))
        XCTAssertFalse(heard.bassPresent)
    }

    func testAReadingIsTakenWhenTheBassComesOrGoes() {
        func sound(bassUnder: Double) -> SoundReading { SoundReading(loudness: -4, bass: -4 - bassUnder, silent: false) }
        var heard = HeardSound()
        XCTAssertTrue(heard.take(sound(bassUnder: 20)))
        XCTAssertFalse(heard.bassPresent)
        XCTAssertFalse(heard.take(sound(bassUnder: 10)), "the same loudness, and 10 dB under is not bass yet")
        XCTAssertTrue(heard.take(sound(bassUnder: 7)), "the bass is there")
        XCTAssertTrue(heard.bassPresent)
        XCTAssertFalse(heard.take(sound(bassUnder: 10)), "it stays down to 11 dB under")
        XCTAssertTrue(heard.bassPresent)
        XCTAssertTrue(heard.take(sound(bassUnder: 12)), "the bass is gone")
        XCTAssertFalse(heard.bassPresent)
        XCTAssertEqual(heard.sound, sound(bassUnder: 12))
    }

    func testAutoHearsTheBassAsTheScreenShowsIt() {
        // Auto is fed the readings the screen takes: its own memory of the bass gives the same answer.
        var heard = HeardSound()
        var auto = AutoScenes()
        for step in 0..<2000 {
            let loudness = -8 + 5 * sin(Double(step) * 0.013)
            let under = 9.5 + 4 * sin(Double(step) * 0.071)
            if heard.take(SoundReading(loudness: loudness, bass: loudness - under, silent: false)) {
                _ = auto.update(sound: heard.sound, beat: Double(step) / 10, active: true)
                XCTAssertEqual(auto.bassPresent, heard.bassPresent, "reading \(step)")
            }
        }
    }

    // MARK: A track

    /// One part of a track: how long it lasts, its loudness in dBFS, and whether it has bass
    /// (3 dB under the loudness) or none (20 dB under).
    private typealias Section = (seconds: Double, loudness: Double, bass: Bool)

    /// The readings of a track as the sound meter reports them, ten times a second: the loudness
    /// is the mean power of the last second, the bass that of the last half second. `wobble` moves
    /// the loudness of each tenth of a second by up to that many decibels.
    private func track(_ sections: [Section], wobble: Double = 0) -> [SoundReading] {
        var full: [Double] = []
        var low: [Double] = []
        for section in sections {
            for _ in 0..<Int((section.seconds * 10).rounded()) {
                let decibels = section.loudness + wobble * sin(Double(full.count) * 0.7)
                full.append(pow(10, decibels / 10))
                low.append(pow(10, (decibels - (section.bass ? 3 : 20)) / 10))
            }
        }
        func mean(_ values: [Double], last count: Int, at index: Int) -> Double {
            let window = values[max(0, index - count + 1)...index]
            return 10 * log10(window.reduce(0, +) / Double(window.count))
        }
        return full.indices.map { index in
            SoundReading(loudness: mean(full, last: 10, at: index), bass: mean(low, last: 5, at: index), silent: false)
        }
    }

    /// Runs a track at 140 BPM and returns every automatic change with its time in seconds.
    private func changes(in readings: [SoundReading]) -> [(level: AutoLevel, seconds: Double, beat: Double)] {
        var auto = AutoScenes()
        var out: [(level: AutoLevel, seconds: Double, beat: Double)] = []
        for (index, sound) in readings.enumerated() {
            let seconds = Double(index) / 10
            let beat = seconds * 140 / 60
            if let level = auto.update(sound: sound, beat: beat, active: true) { out.append((level, seconds, beat)) }
        }
        return out
    }

    /// Intro, a loud build without bass, drop, breakdown, drop, outro.
    private static let dubstep: [Section] = [
        (20, -16, true), (10, -5, false), (30, -3, true), (30, -18, true), (30, -3, true), (20, -18, true),
    ]

    func testTheSectionsOfATrackGiveBuildDropBreakdownDropBreakdown() {
        let found = changes(in: track(Self.dubstep))
        // A hard cut from a drop to a breakdown may show Build on the way down (the bass of the
        // last half second is gone before the loudness of the last second is); that stop is left out.
        var parts: [AutoLevel] = []
        for (index, change) in found.enumerated() {
            let passing = change.level == .medium && index > 0 && found[index - 1].level == .loud
            if !passing { parts.append(change.level) }
        }
        XCTAssertEqual(parts, [.medium, .loud, .quiet, .loud, .quiet])

        // The build is loud enough for a drop from its first second, and has no bass: it plays Build.
        XCTAssertEqual(found[0].level, .medium)
        XCTAssertEqual(found[0].seconds - 20, 0.3 + 2 * 60 / 140, accuracy: 0.25, "two beats into the build")
        let drops = found.filter { $0.level == .loud }.map(\.seconds)
        XCTAssertEqual(drops.count, 2)
        XCTAssertEqual(drops[0], 30, accuracy: 0.31, "the drop is on when its bass is heard")
        XCTAssertEqual(drops[1], 90, accuracy: 0.61, "from a breakdown the last second has to fill with the drop")
        // The drop scene is left within a second and a half of the drop's end.
        let left = found.enumerated().filter { $0.offset > 0 && found[$0.offset - 1].level == .loud }.map(\.element.seconds)
        XCTAssertEqual(left.count, 2)
        XCTAssertEqual(left[0] - 60, 1.1, accuracy: 0.5)
        XCTAssertEqual(left[1] - 120, 1.1, accuracy: 0.5)
        for (previous, next) in zip(found, found.dropFirst()) where next.level != .loud && previous.level != .loud {
            XCTAssertGreaterThanOrEqual(next.beat - previous.beat, 8 - 1e-9, "\(previous) then \(next)")
        }
    }

    func testKillingTheBassOfATrackShowsBuildInUnderASecondAndTheBassBringsTheDropBack() {
        // A drop, eight seconds with the bass turned off on the mixer, the drop again.
        let found = changes(in: track([(25, -3, true), (8, -3.5, false), (20, -3, true)]))
        XCTAssertEqual(found.map(\.level), [.loud, .medium, .loud])
        // Half a second for the bass of the last half second to go, and one beat.
        XCTAssertEqual(found[1].seconds - 25, 0.9, accuracy: 0.25)
        XCTAssertEqual(found[2].seconds - 33, 0.2, accuracy: 0.21, "the kick is heard within a quarter of a second")
    }

    func testAHeavyGrooveBelowTheDropThresholdNeverReadsAsADrop() {
        // A groove with all the bass it has, at −9 dBFS for two minutes: the loudest thing heard,
        // and still not a drop, because the meter is the true level and not a share of a recent peak.
        let found = changes(in: track([(120, -9, true)], wobble: 1))
        XCTAssertEqual(found.map(\.level), [.medium])
    }

    func testAReadingThatHoversAroundAThresholdDoesNotFlap() {
        /// Ten seconds at `first`, then a minute swinging ±0.03 around `center`, a little over once a second.
        func hovering(after first: Double, around center: Double) -> [SoundReading] {
            [SoundReading](repeating: .meter(first), count: 100) + (0..<600).map { .meter(center + 0.03 * sin(Double($0) * 0.7)) }
        }
        // 0.72–0.78 after a drop dips under "down from loud" for a quarter of a second at a time,
        // never for a whole beat.
        XCTAssertEqual(changes(in: hovering(after: 0.9, around: 0.75)).map(\.level), [.loud])
        // 0.52–0.58 after a medium part does the same around "down from medium".
        XCTAssertEqual(changes(in: hovering(after: 0.7, around: 0.55)).map(\.level), [.medium])
        // From quiet the same reading is simply quiet.
        XCTAssertTrue(changes(in: hovering(after: 0.3, around: 0.55)).isEmpty)
        // Around "Drop starts at" the drop begins once and stays.
        XCTAssertEqual(changes(in: hovering(after: 0.7, around: 0.8)).map(\.level), [.medium, .loud])
    }
}
