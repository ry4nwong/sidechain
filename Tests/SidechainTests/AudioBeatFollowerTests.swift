import XCTest
@testable import SidechainTempo

/// A linear beat timeline like Link's: one tempo and one anchor. `follow` uses the maths of
/// `ls_link_follow_beat_at`, so the follower is tested against what Link does with its decisions.
private struct FakeTimeline {
    var bpm = 120.0
    var anchorBeat = 0.0
    var anchorTime = 0.0
    private(set) var follows: [AudioBeatFollower.Follow] = []

    func beat(at time: TimeInterval) -> Double { anchorBeat + (time - anchorTime) * bpm / 60 }

    func reading(at time: TimeInterval) -> AudioBeatFollower.LinkReading {
        AudioBeatFollower.LinkReading(bpm: bpm, beat: beat(at: time))
    }

    mutating func follow(_ follow: AudioBeatFollower.Follow) {
        let position = Double(follow.beatInBar - 1)
        let current = beat(at: follow.time)
        let target = ((current - position) / 4).rounded() * 4 + position
        bpm = follow.bpm
        anchorBeat = target
        anchorTime = follow.time
        follows.append(follow)
    }
}

final class AudioBeatFollowerTests: XCTestCase {
    private typealias Follow = AudioBeatFollower.Follow
    private typealias Reading = AudioBeatFollower.LinkReading

    private func event(_ index: Int, bpm: Double = 140, time: TimeInterval = 100) -> AudioBeatEvent {
        AudioBeatEvent(bpm: bpm, time: time, beatIndex: index)
    }

    /// A follower whose bar count is already tied to Link: beat index 0 is bar position 1.
    private func settledFollower() -> AudioBeatFollower {
        var follower = AudioBeatFollower()
        let first = follower.decide(event(0), locked: true, offsetMs: 0) { _ in Reading(bpm: 140, beat: 0) }
        XCTAssertEqual(first, .inStep)
        return follower
    }

    // MARK: Lock

    func testNothingIsSentWithoutALock() {
        var follower = AudioBeatFollower()
        var asked = false
        let decision = follower.decide(event(0), locked: false, offsetMs: 0) { _ in
            asked = true
            return Reading(bpm: 120, beat: 7.4)
        }
        XCTAssertEqual(decision, .ignore)
        XCTAssertFalse(asked, "Link is not even read while the beat is not trusted")
    }

    func testLosingTheLockStopsFollowingAndTheBarCountSurvivesIt() {
        var follower = settledFollower()
        // Coasting through a breakdown: the analyser keeps counting, nothing is sent.
        for index in 1...8 {
            let decision = follower.decide(event(index), locked: false, offsetMs: 0) { _ in Reading(bpm: 120, beat: 3.3) }
            XCTAssertEqual(decision, .ignore)
        }
        // Locked again on beat 9: 9 % 4 = 1, the second beat of the bar, as if nothing happened.
        let decision = follower.decide(event(9), locked: true, offsetMs: 0) { _ in Reading(bpm: 140, beat: 8.8) }
        XCTAssertEqual(decision, .follow(Follow(bpm: 140, beatInBar: 2, time: 100)))
    }

    // MARK: Bar position

    func testBarPositionCountsWithTheBeatIndex() {
        var follower = settledFollower()
        for index in 1...9 {
            // Link half a beat away, so every beat is sent and shows its bar position.
            let decision = follower.decide(event(index), locked: true, offsetMs: 0) { _ in Reading(bpm: 140, beat: Double(index) + 0.4) }
            XCTAssertEqual(decision, .follow(Follow(bpm: 140, beatInBar: index % 4 + 1, time: 100)), "beat \(index)")
        }
    }

    func testANewAnalyserKeepsTheBarLinkAlreadyHas() {
        // The count of a new analyser starts at 0 anywhere in the bar. Link is near beat 10 (the
        // third beat of its bar): the first follow only pulls the beat in, it does not move the bar.
        var follower = AudioBeatFollower()
        var decision = follower.decide(event(0), locked: true, offsetMs: 0) { _ in Reading(bpm: 140, beat: 10.3) }
        XCTAssertEqual(decision, .follow(Follow(bpm: 140, beatInBar: 3, time: 100)))
        decision = follower.decide(event(1), locked: true, offsetMs: 0) { _ in Reading(bpm: 140, beat: 11.2) }
        XCTAssertEqual(decision, .follow(Follow(bpm: 140, beatInBar: 4, time: 100)))
        decision = follower.decide(event(2), locked: true, offsetMs: 0) { _ in Reading(bpm: 140, beat: 12.2) }
        XCTAssertEqual(decision, .follow(Follow(bpm: 140, beatInBar: 1, time: 100)))

        // Negative Link beats (right after a session start) count the same way: −1.4 is nearest to
        // −1, the fourth beat of a bar.
        var early = AudioBeatFollower()
        decision = early.decide(event(5), locked: true, offsetMs: 0) { _ in Reading(bpm: 140, beat: -1.4) }
        XCTAssertEqual(decision, .follow(Follow(bpm: 140, beatInBar: 4, time: 100)))
    }

    func testResetTiesTheBarToLinkAgain() {
        var follower = settledFollower()
        follower.reset()
        // After a restart the count begins at 0 again while Link is on the fourth beat of its bar.
        let decision = follower.decide(event(0), locked: true, offsetMs: 0) { _ in Reading(bpm: 140, beat: 7.1) }
        XCTAssertEqual(decision, .follow(Follow(bpm: 140, beatInBar: 4, time: 100)))
    }

    func testABarThatMovedInLinkIsPutBack() {
        var follower = settledFollower()
        // Exactly on a beat, but the wrong one of the bar (someone else moved the timeline).
        let decision = follower.decide(event(4), locked: true, offsetMs: 0) { _ in Reading(bpm: 140, beat: 5) }
        XCTAssertEqual(decision, .follow(Follow(bpm: 140, beatInBar: 1, time: 100)))
    }

    // MARK: Thresholds

    func testNoFollowWhileLinkAlreadyAgrees() {
        var follower = settledFollower()
        let beat = 60.0 / 140
        XCTAssertEqual(follower.decide(event(4), locked: true, offsetMs: 0) { _ in Reading(bpm: 140, beat: 4) }, .inStep)
        // 0.04 BPM and 8 ms apart: still the same beat for the lights.
        XCTAssertEqual(follower.decide(event(5), locked: true, offsetMs: 0) { _ in Reading(bpm: 140.04, beat: 5 + 0.008 / beat) }, .inStep)
        XCTAssertEqual(follower.decide(event(6), locked: true, offsetMs: 0) { _ in Reading(bpm: 139.96, beat: 6 - 0.008 / beat) }, .inStep)
    }

    func testFollowsWhenTheTempoDiffers() {
        var follower = settledFollower()
        let expected = AudioBeatFollower.Decision.follow(Follow(bpm: 140, beatInBar: 1, time: 100))
        XCTAssertEqual(follower.decide(event(4), locked: true, offsetMs: 0) { _ in Reading(bpm: 140.06, beat: 4) }, expected)
        XCTAssertEqual(follower.decide(event(4), locked: true, offsetMs: 0) { _ in Reading(bpm: 139.94, beat: 4) }, expected)
        XCTAssertEqual(follower.decide(event(4), locked: true, offsetMs: 0) { _ in Reading(bpm: 120, beat: 4) }, expected)
    }

    func testFollowsWhenThePhaseDiffers() {
        var follower = settledFollower()
        let beat = 60.0 / 140
        let expected = AudioBeatFollower.Decision.follow(Follow(bpm: 140, beatInBar: 2, time: 100))
        XCTAssertEqual(follower.decide(event(5), locked: true, offsetMs: 0) { _ in Reading(bpm: 140, beat: 5 + 0.012 / beat) }, expected)
        XCTAssertEqual(follower.decide(event(5), locked: true, offsetMs: 0) { _ in Reading(bpm: 140, beat: 5 - 0.012 / beat) }, expected)
    }

    func testPhaseIsComparedAroundTheBar() {
        var follower = settledFollower()
        let beat = 60.0 / 140
        // Beat index 8 is the first of a bar; Link is just short of its next bar line.
        XCTAssertEqual(follower.decide(event(8), locked: true, offsetMs: 0) { _ in Reading(bpm: 140, beat: 12 - 0.004 / beat) }, .inStep)
        XCTAssertEqual(
            follower.decide(event(8), locked: true, offsetMs: 0) { _ in Reading(bpm: 140, beat: 12 - 0.017 / beat) },
            .follow(Follow(bpm: 140, beatInBar: 1, time: 100)))
    }

    func testThresholdsAreDocumentedValues() {
        XCTAssertEqual(AudioBeatFollower.tempoTolerance, 0.05)
        XCTAssertEqual(AudioBeatFollower.phaseTolerance, 0.010)
        XCTAssertEqual(AudioBeatFollower.offsetRange, -150...150)
    }

    // MARK: Offset

    /// The time a beat heard at 100 s is pinned to with `offset`, and the time Link was read at.
    private func pinned(_ follower: inout AudioBeatFollower, offset: Double) -> (follow: Follow?, askedAt: TimeInterval?) {
        var askedAt: TimeInterval?
        let decision = follower.decide(event(4), locked: true, offsetMs: offset) { time in
            askedAt = time
            return Reading(bpm: 140, beat: 4.3)
        }
        guard case .follow(let follow) = decision else { return (nil, askedAt) }
        return (follow, askedAt)
    }

    func testOffsetMovesTheBeatInTimeAndLinkIsReadThere() throws {
        var follower = settledFollower()
        // Lights later: the beat is pinned 30 ms after it was heard.
        let later = pinned(&follower, offset: 30)
        XCTAssertEqual(try XCTUnwrap(later.follow).time, 100.030, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(later.askedAt), 100.030, accuracy: 1e-9)
        XCTAssertEqual(later.follow?.beatInBar, 1)
        XCTAssertEqual(later.follow?.bpm, 140)
        // Lights earlier.
        let earlier = pinned(&follower, offset: -45)
        XCTAssertEqual(try XCTUnwrap(earlier.follow).time, 99.955, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(earlier.askedAt), 99.955, accuracy: 1e-9)
    }

    func testOffsetIsLimitedAndBrokenValuesCountAsZero() throws {
        var follower = settledFollower()
        XCTAssertEqual(try XCTUnwrap(pinned(&follower, offset: 900).follow).time, 100.150, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(pinned(&follower, offset: -900).follow).time, 99.850, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(pinned(&follower, offset: .nan).follow).time, 100)
        XCTAssertEqual(try XCTUnwrap(pinned(&follower, offset: .infinity).follow).time, 100)
    }

    // MARK: Broken input

    func testBrokenEventsAreIgnored() {
        var follower = settledFollower()
        for bpm in [Double.nan, .infinity, 0, -140, 19.9, 400.1] {
            let decision = follower.decide(event(4, bpm: bpm), locked: true, offsetMs: 0) { _ in Reading(bpm: 140, beat: 4.4) }
            XCTAssertEqual(decision, .ignore, "\(bpm) BPM")
        }
        for time in [Double.nan, .infinity, -.infinity] {
            let decision = follower.decide(event(4, time: time), locked: true, offsetMs: 0) { _ in Reading(bpm: 140, beat: 4.4) }
            XCTAssertEqual(decision, .ignore, "time \(time)")
        }
    }

    func testWithoutALinkReadingTheBeatIsSent() {
        var follower = AudioBeatFollower()
        XCTAssertEqual(
            follower.decide(event(6), locked: true, offsetMs: 0) { _ in nil }, .follow(Follow(bpm: 140, beatInBar: 1, time: 100)),
            "nothing to compare with: the first beat heard is the first of the bar")
        XCTAssertEqual(
            follower.decide(event(7), locked: true, offsetMs: 0) { _ in nil }, .follow(Follow(bpm: 140, beatInBar: 2, time: 100)))
        // A reading that is not a number is no reading.
        XCTAssertEqual(
            follower.decide(event(8), locked: true, offsetMs: 0) { _ in Reading(bpm: .nan, beat: 3) },
            .follow(Follow(bpm: 140, beatInBar: 3, time: 100)))
    }

    // MARK: Link time

    func testFollowTimeBecomesLinkMicroseconds() {
        // Link counts microseconds of the host clock; the audio side counts seconds of the same clock.
        XCTAssertEqual(Follow(bpm: 140, beatInBar: 1, time: 1234.567_890_4).linkMicros(now: 1234.6), 1_234_567_890)
        XCTAssertEqual(Follow(bpm: 140, beatInBar: 4, time: 86_400.000_000_6).linkMicros(now: 86_400), 86_400_000_001)
        XCTAssertEqual(Follow(bpm: 20, beatInBar: 1, time: 10).linkMicros(now: 12), 10_000_000, "2 s old is the limit")
        XCTAssertEqual(Follow(bpm: 400, beatInBar: 1, time: 12).linkMicros(now: 10), 12_000_000, "2 s ahead is the limit")
    }

    func testFollowsThatWouldPoisonTheTimelineHaveNoLinkTime() {
        XCTAssertNil(Follow(bpm: 140, beatInBar: 1, time: 10).linkMicros(now: 12.01), "too old")
        XCTAssertNil(Follow(bpm: 140, beatInBar: 1, time: 12.01).linkMicros(now: 10), "too far ahead")
        XCTAssertNil(Follow(bpm: 140, beatInBar: 1, time: .nan).linkMicros(now: 10))
        XCTAssertNil(Follow(bpm: 140, beatInBar: 1, time: 10).linkMicros(now: .nan))
        XCTAssertNil(Follow(bpm: 140, beatInBar: 1, time: -1).linkMicros(now: 0), "before the host clock started")
        XCTAssertNil(Follow(bpm: .nan, beatInBar: 1, time: 10).linkMicros(now: 10))
        XCTAssertNil(Follow(bpm: 19, beatInBar: 1, time: 10).linkMicros(now: 10))
        XCTAssertNil(Follow(bpm: 401, beatInBar: 1, time: 10).linkMicros(now: 10))
        XCTAssertNil(Follow(bpm: 140, beatInBar: 0, time: 10).linkMicros(now: 10))
        XCTAssertNil(Follow(bpm: 140, beatInBar: 5, time: 10).linkMicros(now: 10))
    }

    // MARK: With the analyser

    /// Runs audio through the analyser and the follower into a timeline, as the app does, and
    /// counts the analyser's beats and what the follower made of them.
    private func run(
        _ samples: [Float], into timeline: inout FakeTimeline, analyzer: inout AudioBeatAnalyzer, follower: inout AudioBeatFollower,
        startSample: Int = 0, origin: TimeInterval = 5000, offsetMs: Double = 0
    ) -> (events: Int, follows: Int, inStep: Int) {
        var counts = (events: 0, follows: 0, inStep: 0)
        var index = 0
        while index < samples.count {
            let end = min(index + 512, samples.count)
            let time = origin + Double(startSample + index) / DrumSynth.sampleRate
            let events = analyzer.process(Array(samples[index..<end]), at: time)
            let locked = analyzer.status.locked
            for event in events {
                counts.events += 1
                let current = timeline
                switch follower.decide(event, locked: locked, offsetMs: offsetMs, link: { current.reading(at: $0) }) {
                case .ignore: break
                case .inStep: counts.inStep += 1
                case .follow(let follow):
                    counts.follows += 1
                    timeline.follow(follow)
                }
            }
            index = end
        }
        return counts
    }

    /// The largest distance in seconds from a true beat to the timeline's nearest whole beat.
    private func worstBeatError(_ timeline: FakeTimeline, truth: [Double], origin: TimeInterval) -> Double {
        var worst = 0.0
        for beat in truth {
            let position = timeline.beat(at: origin + beat)
            let off = abs(position - position.rounded()) * 60 / timeline.bpm
            worst = max(worst, off)
        }
        return worst
    }

    func testTimelineFollowsTheMusicFrom140To150() {
        let origin = 5000.0
        let changeAt = 16.0
        let seconds = changeAt + 16
        var synth = DrumSynth(seconds: seconds)
        let before = DrumSynth.beats(bpm: 140, from: 0.1, to: changeAt)
        let after = DrumSynth.beats(bpm: 150, from: (before.last ?? 0) + 60.0 / 140, to: seconds)
        synth.halfTime(beats: before, bpm: 140)
        synth.halfTime(beats: after, bpm: 150, firstIndex: before.count)

        var analyzer = AudioBeatAnalyzer(sampleRate: DrumSynth.sampleRate)
        var follower = AudioBeatFollower()
        var timeline = FakeTimeline(bpm: 120, anchorBeat: 33.7, anchorTime: origin - 3)
        let split = Int(changeAt * DrumSynth.sampleRate)

        let first = run(Array(synth.samples[..<split]), into: &timeline, analyzer: &analyzer, follower: &follower, origin: origin)
        XCTAssertTrue(analyzer.status.locked)
        XCTAssertEqual(timeline.bpm, 140, accuracy: 1.5)
        XCTAssertGreaterThan(first.follows, 0)
        // The beats of the last four seconds before the change lie on the timeline's beats.
        XCTAssertLessThan(worstBeatError(timeline, truth: before.filter { $0 > changeAt - 4 }, origin: origin), 0.012)

        _ = run(
            Array(synth.samples[split...]), into: &timeline, analyzer: &analyzer, follower: &follower, startSample: split,
            origin: origin)
        XCTAssertTrue(analyzer.status.locked, "locked again 16 s after the change")
        XCTAssertEqual(timeline.bpm, 150, accuracy: 1.5)
        XCTAssertLessThan(worstBeatError(timeline, truth: after.filter { $0 > seconds - 4 }, origin: origin), 0.012)
    }

    func testSteadyMusicDoesNotRepinEveryBeat() {
        let origin = 5000.0
        let (samples, beats) = DrumSynth.fourOnTheFloor(bpm: 128, seconds: 40)
        var analyzer = AudioBeatAnalyzer(sampleRate: DrumSynth.sampleRate)
        var follower = AudioBeatFollower()
        var timeline = FakeTimeline(bpm: 120, anchorBeat: 0, anchorTime: origin)
        let split = Int(16 * DrumSynth.sampleRate)
        _ = run(Array(samples[..<split]), into: &timeline, analyzer: &analyzer, follower: &follower, origin: origin)
        let steady = run(
            Array(samples[split...]), into: &timeline, analyzer: &analyzer, follower: &follower, startSample: split, origin: origin)
        XCTAssertGreaterThan(steady.events, 45, "about 51 beats in 24 s")
        XCTAssertEqual(steady.follows + steady.inStep, steady.events, "locked all the way: every beat follows or confirms")
        XCTAssertLessThan(steady.follows, steady.events / 2, "a steady beat is mostly left alone: \(steady)")
        XCTAssertLessThan(worstBeatError(timeline, truth: beats.filter { $0 > 36 }, origin: origin), 0.012)
    }

    func testOffsetShiftsTheTimelineAgainstTheMusic() {
        let origin = 5000.0
        let (samples, beats) = DrumSynth.fourOnTheFloor(bpm: 128, seconds: 20)
        var analyzer = AudioBeatAnalyzer(sampleRate: DrumSynth.sampleRate)
        var follower = AudioBeatFollower()
        var timeline = FakeTimeline(bpm: 120, anchorBeat: 0, anchorTime: origin)
        _ = run(samples, into: &timeline, analyzer: &analyzer, follower: &follower, origin: origin, offsetMs: 60)
        // Lights later by 60 ms: the timeline's beats fall 60 ms after the kicks.
        let late = beats.filter { $0 > 16 }.map { $0 + 0.060 }
        XCTAssertLessThan(worstBeatError(timeline, truth: late, origin: origin), 0.012)
    }
}
