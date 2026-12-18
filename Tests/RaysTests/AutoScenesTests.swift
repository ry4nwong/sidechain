import XCTest
@testable import RaysCore
@testable import RaysEngine

/// Auto: the music's bass energy picks one of three levels, and each level plays a pad.
final class AutoScenesTests: XCTestCase {
    /// One automatic change: the level asked for and the beat it was asked on.
    private struct Change: Equatable {
        var level: AutoLevel
        var beat: Double
    }

    /// Feeds `energy` every tenth of a beat from `start` up to (not including) `end`.
    @discardableResult
    private func feed(
        _ auto: inout AutoScenes, energy: Double, from start: Double, to end: Double, active: Bool = true
    ) -> [Change] {
        var changes: [Change] = []
        let steps = Int(((end - start) * 10).rounded())
        for step in 0..<steps {
            let beat = start + Double(step) / 10
            if let level = auto.update(energy: energy, beat: beat, active: active) { changes.append(Change(level: level, beat: beat)) }
        }
        return changes
    }

    // MARK: Thresholds

    func testStartsQuietAndStaysQuietBelowTheMediumThreshold() {
        var auto = AutoScenes()
        XCTAssertEqual(auto.level, .quiet)
        XCTAssertEqual(feed(&auto, energy: 0.34, from: 0, to: 64), [])
        XCTAssertEqual(auto.level, .quiet)
    }

    func testGoesUpToMediumAt035() {
        var auto = AutoScenes()
        let changes = feed(&auto, energy: 0.35, from: 0, to: 16)
        XCTAssertEqual(changes.map(\.level), [.medium])
        XCTAssertEqual(auto.level, .medium)
    }

    func testGoesUpToLoudAt070FromQuietAndFromMedium() {
        var fromQuiet = AutoScenes()
        XCTAssertNil(fromQuiet.update(energy: 0.69, beat: 0, active: true))
        XCTAssertEqual(fromQuiet.update(energy: 0.70, beat: 0.1, active: true), .loud)
        XCTAssertEqual(fromQuiet.level, .loud)

        var fromMedium = AutoScenes()
        fromMedium.reset(to: 0.5)
        XCTAssertEqual(fromMedium.level, .medium)
        XCTAssertEqual(fromMedium.update(energy: 0.9, beat: 0, active: true), .loud)
    }

    func testMediumHoldsDownTo020AndThenGoesQuiet() {
        var auto = AutoScenes()
        auto.reset(to: 0.5)
        XCTAssertEqual(feed(&auto, energy: 0.20, from: 0, to: 64), [], "0.20 is still medium: the way down is lower than the way up")
        XCTAssertEqual(feed(&auto, energy: 0.19, from: 64, to: 80).map(\.level), [.quiet])
    }

    func testLoudHoldsDownTo050ThenGoesToMediumOrStraightToQuiet() {
        var auto = AutoScenes()
        auto.reset(to: 0.9)
        XCTAssertEqual(auto.level, .loud)
        XCTAssertEqual(feed(&auto, energy: 0.50, from: 0, to: 64), [], "0.50 is still loud")
        XCTAssertEqual(feed(&auto, energy: 0.49, from: 64, to: 80).map(\.level), [.medium])

        var sudden = AutoScenes()
        sudden.reset(to: 0.9)
        XCTAssertEqual(feed(&sudden, energy: 0.06, from: 0, to: 16).map(\.level), [.quiet], "a breakdown after a drop: no stop at medium")
    }

    func testThresholdsAreTheOnesOfTheDesign() {
        let thresholds = AutoThresholds()
        XCTAssertEqual(thresholds.medium, 0.35)
        XCTAssertEqual(thresholds.drop, 0.70)
        XCTAssertEqual(thresholds.leaveLoud, 0.50)
        XCTAssertEqual(thresholds.leaveMedium, 0.20)
        XCTAssertEqual(AutoScenes().thresholds, thresholds)
        XCTAssertEqual(AutoScenes.holdBeats, 2)
        XCTAssertEqual(AutoScenes.minimumBeatsBetweenChanges, 8)
    }

    // MARK: Thresholds the user moved

    func testMovedThresholdsDecideTheLevels() {
        var auto = AutoScenes(thresholds: AutoThresholds(medium: 0.5, drop: 0.9))
        XCTAssertEqual(feed(&auto, energy: 0.49, from: 0, to: 16), [], "0.49 was medium with the defaults")
        XCTAssertEqual(feed(&auto, energy: 0.5, from: 16, to: 32).map(\.level), [.medium])
        XCTAssertNil(auto.update(energy: 0.89, beat: 32, active: true), "0.89 was a drop with the defaults")
        XCTAssertEqual(auto.update(energy: 0.9, beat: 32.1, active: true), .loud)
        XCTAssertEqual(feed(&auto, energy: 0.70, from: 33, to: 64), [], "loud holds down to 0.9 − 0.2")
        XCTAssertEqual(feed(&auto, energy: 0.69, from: 64, to: 80).map(\.level), [.medium])
        XCTAssertEqual(feed(&auto, energy: 0.35, from: 80, to: 100), [], "medium holds down to 0.5 − 0.15")
        XCTAssertEqual(feed(&auto, energy: 0.34, from: 100, to: 120).map(\.level), [.quiet])
    }

    func testThresholdsMovedWhileRunningJudgeTheNextReadings() {
        var auto = AutoScenes()
        XCTAssertEqual(feed(&auto, energy: 0.6, from: 0, to: 4).map(\.level), [.medium])
        auto.thresholds.setDrop(0.55)
        XCTAssertEqual(auto.level, .medium, "moving a threshold changes nothing by itself")
        XCTAssertEqual(auto.update(energy: 0.6, beat: 4, active: true), .loud)
        auto.reset(to: 0.5)
        XCTAssertEqual(auto.level, .medium, "reset uses the moved thresholds too")
    }

    func testTheFallingThresholdsFollowTheRisingOnes() {
        let moved = AutoThresholds(medium: 0.45, drop: 0.80)
        XCTAssertEqual(moved.leaveMedium, 0.30)
        XCTAssertEqual(moved.leaveLoud, 0.60)
    }

    func testTheFallingThresholdsAtTheExtremes() {
        let lowest = AutoThresholds(medium: 0.05, drop: 0.15)
        XCTAssertEqual(lowest.leaveMedium, 0.02, "never below 0.02, so silence always ends a level")
        XCTAssertEqual(lowest.leaveLoud, 0.02)
        XCTAssertEqual(lowest.level(for: 0.03, from: .loud), .loud)
        XCTAssertEqual(lowest.level(for: 0.01, from: .loud), .quiet, "both fall together: no stop at medium")
        XCTAssertEqual(lowest.level(for: 0.01, from: .medium), .quiet)

        let highest = AutoThresholds(medium: 0.85, drop: 0.95)
        XCTAssertEqual(highest.leaveMedium, 0.70)
        XCTAssertEqual(highest.leaveLoud, 0.75)

        // Every position of the two sliders: each level ends below where it begins, and loud
        // never ends below where medium ends.
        for m in stride(from: 5, through: 95, by: 5) {
            for d in stride(from: 5, through: 95, by: 5) {
                let t = AutoThresholds(medium: Double(m) / 100, drop: Double(d) / 100)
                XCTAssertLessThan(t.leaveMedium, t.medium, "\(t)")
                XCTAssertLessThan(t.leaveLoud, t.drop, "\(t)")
                XCTAssertGreaterThanOrEqual(t.leaveMedium, 0.02, "\(t)")
                XCTAssertGreaterThanOrEqual(t.leaveLoud, t.leaveMedium, "\(t)")
            }
        }
    }

    func testThresholdsAreLimitedAndKeepTheirDistance() {
        var t = AutoThresholds()
        t.setMedium(0.65)
        XCTAssertEqual(t.medium, 0.65)
        XCTAssertEqual(t.drop, 0.75, "Drop is pushed up to stay 0.10 above Medium")
        t.setDrop(0.40)
        XCTAssertEqual(t.drop, 0.40)
        XCTAssertEqual(t.medium, 0.30, "Medium is pushed down to stay 0.10 below Drop")
        t.setMedium(2)
        XCTAssertEqual(t.medium, 0.85, "the highest Medium that leaves room for Drop")
        XCTAssertEqual(t.drop, 0.95)
        t.setDrop(-1)
        XCTAssertEqual(t.drop, 0.15, "the lowest Drop that leaves room for Medium")
        XCTAssertEqual(t.medium, 0.05)
        t.setMedium(.nan)
        XCTAssertEqual(t.medium, 0.35, "not a number: the default")
        t.setDrop(.infinity)
        XCTAssertEqual(t.drop, 0.70)
        XCTAssertEqual(t, AutoThresholds())

        XCTAssertEqual(AutoThresholds(medium: 0.6, drop: 0.3).medium, 0.6, "Medium as given…")
        XCTAssertEqual(AutoThresholds(medium: 0.6, drop: 0.3).drop, 0.7, "…and Drop raised above it")
    }

    func testThresholdsAreKeptToHundredths() {
        // A slider in steps of 0.05 gives 7 × 0.05 = 0.35000000000000003: still the default.
        var t = AutoThresholds()
        t.setMedium(7 * 0.05)
        t.setDrop(14 * 0.05)
        XCTAssertEqual(t, AutoThresholds())
        t.setMedium(0.4049)
        XCTAssertEqual(t.medium, 0.40)
    }

    // MARK: Hold

    func testAChangeWaitsUntilTheNewLevelHasHeldForTwoBeats() {
        var auto = AutoScenes()
        let changes = feed(&auto, energy: 0.5, from: 10, to: 20)
        XCTAssertEqual(changes, [Change(level: .medium, beat: 12)])
    }

    func testAHoldThatIsInterruptedStartsAgain() {
        var auto = AutoScenes()
        XCTAssertEqual(feed(&auto, energy: 0.5, from: 0, to: 1.5), [])
        XCTAssertEqual(feed(&auto, energy: 0.1, from: 1.5, to: 1.6), [], "back to quiet for one reading")
        let changes = feed(&auto, energy: 0.5, from: 1.6, to: 8)
        XCTAssertEqual(changes.count, 1)
        XCTAssertEqual(changes.first?.level, .medium)
        XCTAssertEqual(changes.first?.beat ?? 0, 3.6, accuracy: 1e-9, "two beats after the level came back")
    }

    func testAHoldForAnotherLevelStartsAgain() {
        var auto = AutoScenes()
        auto.reset(to: 0.9)
        XCTAssertEqual(feed(&auto, energy: 0.4, from: 0, to: 1.5), [], "towards medium")
        let changes = feed(&auto, energy: 0.1, from: 1.5, to: 8)
        XCTAssertEqual(changes.count, 1)
        XCTAssertEqual(changes.first?.level, .quiet)
        XCTAssertEqual(changes.first?.beat ?? 0, 3.5, accuracy: 1e-9, "quiet has to hold for its own two beats")
    }

    // MARK: Time between changes

    func testAutomaticChangesAreAtLeastEightBeatsApart() {
        var auto = AutoScenes()
        XCTAssertEqual(feed(&auto, energy: 0.5, from: 0, to: 3), [Change(level: .medium, beat: 2)])
        let changes = feed(&auto, energy: 0.1, from: 3, to: 20)
        XCTAssertEqual(changes, [Change(level: .quiet, beat: 10)], "held since beat 3, but the last change was on beat 2")
    }

    func testEightBeatsCountFromTheJumpToLoudToo() {
        var auto = AutoScenes()
        XCTAssertEqual(auto.update(energy: 0.95, beat: 4, active: true), .loud)
        let changes = feed(&auto, energy: 0.05, from: 4.1, to: 20)
        XCTAssertEqual(changes.count, 1)
        XCTAssertEqual(changes.first?.level, .quiet)
        XCTAssertEqual(changes.first?.beat ?? 0, 12, accuracy: 1e-9)
    }

    func testTheJumpToLoudIsImmediateAlsoRightAfterAnotherChange() {
        var auto = AutoScenes()
        XCTAssertEqual(feed(&auto, energy: 0.5, from: 0, to: 2.5), [Change(level: .medium, beat: 2)])
        XCTAssertEqual(auto.update(energy: 0.8, beat: 2.5, active: true), .loud, "the drop is never late")
        XCTAssertEqual(auto.level, .loud)
    }

    func testALevelThatIsAlreadyPlayingIsNotAskedForAgain() {
        var auto = AutoScenes()
        XCTAssertEqual(auto.update(energy: 0.95, beat: 0, active: true), .loud)
        XCTAssertEqual(feed(&auto, energy: 0.95, from: 0.1, to: 64), [])
    }

    // MARK: Active

    func testInactiveInputNeverChangesTheLevel() {
        var auto = AutoScenes()
        XCTAssertEqual(feed(&auto, energy: 0.95, from: 0, to: 64, active: false), [])
        XCTAssertEqual(auto.level, .quiet)
        auto.reset(to: 0.9)
        XCTAssertEqual(feed(&auto, energy: 0.0, from: 64, to: 128, active: false), [])
        XCTAssertEqual(auto.level, .loud)
    }

    func testAHoldDoesNotCountWhileInactive() {
        var auto = AutoScenes()
        XCTAssertEqual(feed(&auto, energy: 0.5, from: 0, to: 1.5), [])
        XCTAssertEqual(feed(&auto, energy: 0.5, from: 1.5, to: 30, active: false), [])
        let changes = feed(&auto, energy: 0.5, from: 30, to: 40)
        XCTAssertEqual(changes, [Change(level: .medium, beat: 32)], "two beats of music after it came back")
    }

    func testReadingsThatAreNotNumbersAreIgnored() {
        var auto = AutoScenes()
        XCTAssertNil(auto.update(energy: .nan, beat: 0, active: true))
        XCTAssertNil(auto.update(energy: .infinity, beat: 1, active: true))
        XCTAssertNil(auto.update(energy: 0.9, beat: .nan, active: true))
        XCTAssertEqual(auto.level, .quiet)
        XCTAssertEqual(auto.update(energy: 0.9, beat: 2, active: true), .loud)
    }

    // MARK: Reset

    func testResetGoesToTheLevelOfTheEnergy() {
        var auto = AutoScenes()
        auto.reset(to: 0.2)
        XCTAssertEqual(auto.level, .quiet)
        auto.reset(to: 0.35)
        XCTAssertEqual(auto.level, .medium)
        auto.reset(to: 0.69)
        XCTAssertEqual(auto.level, .medium)
        auto.reset(to: 0.7)
        XCTAssertEqual(auto.level, .loud)
        auto.reset(to: 0.4)
        XCTAssertEqual(auto.level, .medium, "reset has no memory: 0.4 is medium also after loud")
        auto.reset(to: .nan)
        XCTAssertEqual(auto.level, .quiet)
    }

    func testResetForgetsTheHoldAndTheLastChange() {
        var auto = AutoScenes()
        XCTAssertEqual(auto.update(energy: 0.95, beat: 0, active: true), .loud)
        XCTAssertEqual(feed(&auto, energy: 0.1, from: 0.1, to: 1.9), [])
        auto.reset(to: 0.95)
        let changes = feed(&auto, energy: 0.1, from: 1.9, to: 10)
        XCTAssertEqual(changes.count, 1)
        XCTAssertEqual(changes.first?.beat ?? 0, 3.9, accuracy: 1e-9, "a full hold after the reset, and no eight beats to wait")
    }

    // MARK: Beat jumps

    func testABeatThatJumpsBackNeverBringsAChangeForward() {
        var auto = AutoScenes()
        XCTAssertEqual(feed(&auto, energy: 0.5, from: 100, to: 103), [Change(level: .medium, beat: 102)])
        // The timeline is put on another bar: the beat count starts again far below.
        let changes = feed(&auto, energy: 0.1, from: 0, to: 20)
        XCTAssertEqual(changes, [Change(level: .quiet, beat: 8)], "eight beats counted from the jump")
    }

    // MARK: A track

    /// The bass energy of a track as the analyser reports it, ten times a second: it follows the
    /// music within a beat on the way up (time constant 0.05 s) and falls with a time constant of
    /// 2 s, the values of `EnergyMeter`. `wobble` moves each section's value by ±0.05.
    private func track(_ sections: [(seconds: Double, energy: Double)], smoothed: Bool) -> [Double] {
        let attack = 1 - exp(-0.1 / 0.05)
        let release = 1 - exp(-0.1 / 2)
        var value = sections.first?.energy ?? 0
        var out: [Double] = []
        var index = 0
        for section in sections {
            for _ in 0..<Int((section.seconds * 10).rounded()) {
                let wobble = 0.05 * sin(Double(index) * 0.7)
                let target = min(1, max(0, section.energy + wobble))
                if smoothed {
                    value += (target > value ? attack : release) * (target - value)
                } else {
                    value = target
                }
                out.append(value)
                index += 1
            }
        }
        return out
    }

    /// Runs a track at 140 BPM and returns every automatic change with its time in seconds.
    private func changes(in energies: [Double]) -> [(level: AutoLevel, seconds: Double, beat: Double)] {
        var auto = AutoScenes()
        var out: [(level: AutoLevel, seconds: Double, beat: Double)] = []
        for (index, energy) in energies.enumerated() {
            let seconds = Double(index) / 10
            let beat = seconds * 140 / 60
            if let level = auto.update(energy: energy, beat: beat, active: true) { out.append((level, seconds, beat)) }
        }
        return out
    }

    /// Intro, drop, breakdown, drop, outro with the values read from a real dubstep track.
    private static let dubstep: [(seconds: Double, energy: Double)] = [
        (20, 0.20), (30, 0.95), (30, 0.06), (30, 0.95), (20, 0.06),
    ]

    func testTheSectionsOfATrackGiveQuietLoudQuietLoudQuiet() {
        let found = changes(in: track(Self.dubstep, smoothed: false))
        XCTAssertEqual(found.map(\.level), [.loud, .quiet, .loud, .quiet])
        XCTAssertEqual(found[0].seconds, 20, accuracy: 0.11, "the drop starts with the music")
        XCTAssertEqual(found[1].seconds - 50, 2 * 60 / 140, accuracy: 0.11, "two beats into the breakdown")
        XCTAssertEqual(found[2].seconds, 80, accuracy: 0.11)
    }

    func testTheEnergyAsTheAnalyserReportsItStepsDownThroughMediumAndNeverFlaps() {
        let found = changes(in: track(Self.dubstep, smoothed: true))
        XCTAssertEqual(found.map(\.level), [.loud, .medium, .quiet, .loud, .medium, .quiet])
        XCTAssertEqual(found[0].seconds, 20, accuracy: 0.21, "the drop is on within two readings")
        XCTAssertEqual(found[3].seconds, 80, accuracy: 0.21)
        // The bass reading falls over a few seconds after a drop: the drop scene is left about two
        // seconds into the breakdown, and the quiet scene follows eight beats later.
        XCTAssertEqual(found[1].seconds - 50, 2.2, accuracy: 0.4)
        XCTAssertEqual(found[2].beat - found[1].beat, 8, accuracy: 0.3)
        for (previous, next) in zip(found, found.dropFirst()) where next.level != .loud {
            XCTAssertGreaterThanOrEqual(next.beat - previous.beat, 8 - 1e-9, "\(previous) then \(next)")
        }
    }

    func testAReadingThatHoversAroundAThresholdDoesNotFlap() {
        // 0.45–0.55 after a drop crosses "down from loud" about twice a second, never for two beats.
        let afterDrop = changes(in: track([(10, 0.95), (60, 0.50)], smoothed: false))
        XCTAssertEqual(afterDrop.map(\.level), [.loud])
        // 0.15–0.25 after a medium part crosses "down from medium" the same way.
        let afterMedium = changes(in: track([(10, 0.50), (60, 0.20)], smoothed: false))
        XCTAssertEqual(afterMedium.map(\.level), [.medium])
        // From quiet the same 0.15–0.25 is simply quiet.
        XCTAssertTrue(changes(in: track([(60, 0.20)], smoothed: false)).isEmpty)
    }
}
