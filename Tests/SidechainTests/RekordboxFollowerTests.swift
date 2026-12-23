import XCTest
@testable import SidechainTempo

/// A linear beat timeline like Link's: one tempo, and the beat it has at host time 0.
private struct FakeTimeline {
    var bpm: Double
    var beatAtTime0: Double

    func beat(at time: TimeInterval) -> Double { beatAtTime0 + time * bpm / 60 }

    func reading(at time: TimeInterval) -> AudioBeatFollower.LinkReading {
        AudioBeatFollower.LinkReading(bpm: bpm, beat: beat(at: time))
    }

    /// Re-pins as Link does: at `follow.time` the beat becomes the nearest whole beat with that
    /// place in the bar, and the tempo becomes the beat's.
    mutating func apply(_ follow: AudioBeatFollower.Follow) {
        let place = Double(follow.beatInBar - 1)
        let target = ((beat(at: follow.time) - place) / 4).rounded() * 4 + place
        bpm = follow.bpm
        beatAtTime0 = target - follow.time * bpm / 60
    }

    /// Seconds from `time` to the timeline's nearest beat with `place` (0...3) in the bar.
    func error(place: Int, at time: TimeInterval) -> Double {
        var error = beat(at: time) - Double(place)
        error -= 4 * (error / 4).rounded()
        return abs(error) * 60 / bpm
    }
}

/// A follower, a timeline that is out of step to begin with, and a clock that ticks thirty times a
/// second: wired the way the app wires them.
private struct Rig {
    static let origin = 5000.0

    var follower = RekordboxFollower()
    var timeline = FakeTimeline(bpm: 100, beatAtTime0: 0.37)
    private(set) var follows: [AudioBeatFollower.Follow] = []
    private(set) var inStep = 0
    private(set) var ignored = 0
    private(set) var ticks = 0

    /// Host time of the next update.
    var now: TimeInterval { Self.origin + elapsed }
    /// Seconds from the first update to the next one.
    var elapsed: Double { Double(ticks) / 30 }

    @discardableResult
    mutating func update(_ deck: RekordboxDeck?, map: RekordboxTrackMap?, offsetMs: Double = 0) -> RekordboxFollower.Output {
        let current = timeline
        let output = follower.update(deck: deck, map: map, at: now, offsetMs: offsetMs) { current.reading(at: $0) }
        switch output.beat {
        case .ignore: ignored += 1
        case .inStep: inStep += 1
        case .follow(let follow):
            follows.append(follow)
            timeline.apply(follow)
        }
        ticks += 1
        return output
    }
}

final class RekordboxFollowerTests: XCTestCase {
    private typealias Follow = AudioBeatFollower.Follow
    private typealias Output = RekordboxFollower.Output

    // MARK: Fixtures

    /// Breakdown ×4, Build ×4, Drop from there.
    private func part(ofBar index: Int) -> TrackPart {
        index < 4 ? .breakdown : (index < 8 ? .build : .drop)
    }

    /// A grid at one tempo, beat 1 first, a bar every four beats. 16 bars at 120 BPM: a beat every
    /// 500 ms, a bar every 2 s, 32 s in all.
    private func map(bars count: Int = 16, bpm: Double = 120, firstBeatMs: Double = 0, withBars: Bool = true) -> RekordboxTrackMap {
        let beatMs = 60_000 / bpm
        let beats = (0..<count * 4).map { RekordboxBeat(numberInBar: $0 % 4 + 1, bpm: bpm, timeMs: firstBeatMs + Double($0) * beatMs) }
        let bars = (0..<count).map { index in
            RekordboxBar(
                firstBeat: index * 4, startMs: beats[index * 4].timeMs, endMs: beats[index * 4].timeMs + 4 * beatMs, bass: 0,
                part: part(ofBar: index))
        }
        return RekordboxTrackMap(beats: beats, bars: withBars ? bars : [])
    }

    /// A grid of 8 bars at 120 BPM (to 16 000 ms) and then 8 bars at 140 BPM.
    private func mapWithTempoChange() -> RekordboxTrackMap {
        var beats = (0..<32).map { RekordboxBeat(numberInBar: $0 % 4 + 1, bpm: 120, timeMs: Double($0) * 500) }
        beats += (0..<32).map { RekordboxBeat(numberInBar: $0 % 4 + 1, bpm: 140, timeMs: 16_000 + Double($0) * 60_000 / 140) }
        let bars = stride(from: 0, to: 64, by: 4).map { first in
            RekordboxBar(firstBeat: first, startMs: beats[first].timeMs, endMs: beats[first].timeMs, bass: 0, part: .drop)
        }
        return RekordboxTrackMap(beats: beats, bars: bars)
    }

    /// A deck `seconds` into its track. `coarse` rounds the position down to a multiple of 512
    /// samples (11.6 ms), as a program that moves it once per audio buffer would show it.
    private func deck(at seconds: Double, bpm: Double = 120, coarse: Bool = false) -> RekordboxDeck {
        var samples = Int64((seconds * RekordboxDeck.positionSamplesPerSecond).rounded())
        if coarse { samples = samples / 512 * 512 }
        return RekordboxDeck(bpm: bpm, positionSamples: samples, title: "Track", artist: "Artist", analysisPath: "")
    }

    private func follow(_ output: Output, file: StaticString = #filePath, line: UInt = #line) throws -> Follow {
        guard case .follow(let follow) = output.beat else {
            XCTFail("expected a follow, got \(output.beat)", file: file, line: line)
            throw CancellationError()
        }
        return follow
    }

    private func assertPlace(
        _ output: Output, bar: Int?, beat: Int?, part: TrackPart?, toNext: Int?, file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertEqual(output.bar, bar, "bar", file: file, line: line)
        XCTAssertEqual(output.beatInBar, beat, "beat in the bar", file: file, line: line)
        XCTAssertEqual(output.part, part, "part", file: file, line: line)
        XCTAssertEqual(output.barsToNextPart, toNext, "bars to the next part", file: file, line: line)
    }

    /// The largest distance in seconds between the grid's beats and the timeline's, for the beats
    /// `range` of a 120 BPM grid from 0 whose position 0 played at `Rig.origin`, at `speed`.
    private func worstError(_ timeline: FakeTimeline, beats range: ClosedRange<Int>, speed: Double = 1) -> Double {
        range.map { timeline.error(place: $0 % 4, at: Rig.origin + Double($0) * 0.5 / speed) }.max() ?? 0
    }

    // MARK: 1. Steady play

    func testSteadyPlayIsPinnedOnceAndThenStaysInStep() throws {
        let track = map()
        var rig = Rig()
        var outputs: [Output] = []
        for _ in 0...600 { outputs.append(rig.update(deck(at: rig.elapsed), map: track)) }

        XCTAssertEqual(outputs[0].beat, .ignore, "one reading says nothing about movement")
        let first = try follow(outputs[1])
        XCTAssertEqual(first.bpm, 120)
        XCTAssertEqual(first.beatInBar, 1, "the nearest beat is the track's first")
        XCTAssertEqual(first.time, Rig.origin, accuracy: 1e-6, "position 0 played at the first update")
        XCTAssertTrue(outputs[2...].allSatisfy { $0.beat == .inStep }, "the timeline took the pin: nothing more to send")
        XCTAssertEqual(rig.follows.count, 1)
        XCTAssertEqual(rig.inStep, 599)
        XCTAssertTrue(outputs[1...].allSatisfy { $0.playing && $0.bpm == 120 })
        XCTAssertLessThan(worstError(rig.timeline, beats: 1...39), 0.0005, "the timeline's beats are the grid's")

        // Tick n is n / 30 s into the track. A bar is 2 s, a beat 0.5 s.
        assertPlace(outputs[40], bar: 1, beat: 3, part: .breakdown, toNext: 4)  // 1.33 s
        assertPlace(outputs[230], bar: 4, beat: 4, part: .breakdown, toNext: 1)  // 7.67 s
        assertPlace(outputs[276], bar: 5, beat: 3, part: .build, toNext: 4)  // 9.2 s
        assertPlace(outputs[470], bar: 8, beat: 4, part: .build, toNext: 1)  // 15.67 s
        assertPlace(outputs[500], bar: 9, beat: 2, part: .drop, toNext: nil)  // 16.67 s, drop to the end
    }

    // MARK: 2. The first reading

    func testTheFirstReadingAloneIsNotPlaying() {
        let track = map()
        var rig = Rig()
        let first = rig.update(deck(at: 9.2), map: track)
        XCTAssertEqual(first.beat, .ignore)
        XCTAssertFalse(first.playing, "no move has been seen yet")
        // Nothing has played, so the scene is left alone; the display still says where the deck stands.
        assertPlace(first, bar: 5, beat: 3, part: nil, toNext: 4)
        XCTAssertEqual(first.bpm, 120)
        // A deck that stands still stays that way.
        for _ in 0..<40 { XCTAssertEqual(rig.update(deck(at: 9.2), map: track), first) }
        XCTAssertEqual(rig.ignored, 41)
    }

    // MARK: 3. Coarse readings

    func testCoarseReadingsDoNotRepinTheTimeline() {
        let track = map()
        var rig = Rig()
        var outputs: [Output] = []
        for _ in 0...600 { outputs.append(rig.update(deck(at: rig.elapsed, coarse: true), map: track)) }
        XCTAssertEqual(rig.follows.count, 1, "only the first pin in 20 s: \(rig.follows)")
        XCTAssertEqual(rig.inStep, 599)
        XCTAssertTrue(outputs[2...].allSatisfy { $0.beat == .inStep })
        // The readings are up to 11.6 ms late; the timeline's beats stay within the tolerance of the grid's.
        XCTAssertLessThan(worstError(rig.timeline, beats: 1...39), RekordboxFollower.phaseTolerance)
        assertPlace(outputs[276], bar: 5, beat: 3, part: .build, toNext: 4)
    }

    // MARK: 4. Pitch

    func testAPitchedDeckIsPinnedAtItsOwnTempo() throws {
        let track = map()
        var rig = Rig()
        var outputs: [Output] = []
        // +8 %: 129.6 BPM, and the track runs 1.08 s for every second.
        for _ in 0...600 { outputs.append(rig.update(deck(at: rig.elapsed * 1.08, bpm: 129.6), map: track)) }
        XCTAssertEqual(rig.follows.count, 1, "no second pin in 20 s: \(rig.follows)")
        let first = try follow(outputs[1])
        XCTAssertEqual(first.bpm, 129.6)
        XCTAssertEqual(first.beatInBar, 1)
        // The position is a whole number of samples: half a sample (11 µs) is as exact as a reading gets.
        XCTAssertEqual(first.time, Rig.origin, accuracy: 2e-5)
        XCTAssertTrue(outputs[2...].allSatisfy { $0.beat == .inStep && $0.bpm == 129.6 })
        XCTAssertEqual(rig.timeline.bpm, 129.6)
        // Beat n of the grid sounds at 0.5 n / 1.08 s: 43 of them in 20 s.
        XCTAssertLessThan(worstError(rig.timeline, beats: 1...43, speed: 1.08), 0.0005)
        // The same with coarse readings stays within the tolerance.
        var coarse = Rig()
        for _ in 0...600 { coarse.update(deck(at: coarse.elapsed * 1.08, bpm: 129.6, coarse: true), map: track) }
        XCTAssertEqual(coarse.follows.count, 1)
        XCTAssertLessThan(worstError(coarse.timeline, beats: 1...43, speed: 1.08), RekordboxFollower.phaseTolerance)
    }

    // MARK: 5. A tempo change

    func testATempoChangeDuringPlayIsFollowedOnce() throws {
        let track = map()
        var rig = Rig()
        var outputs: [Output] = []
        var position = 0.0
        // 5 s at 120, then the fader goes to +5 %: 126 BPM, the track running 1.05 times as fast.
        for tick in 0..<450 {
            let fast = tick >= 150
            if tick > 0 { position += (fast ? 1.05 : 1) / 30 }
            outputs.append(rig.update(deck(at: position, bpm: fast ? 126 : 120), map: track))
        }
        XCTAssertEqual(rig.follows.count, 2, "\(rig.follows)")
        XCTAssertTrue(outputs[2..<150].allSatisfy { $0.beat == .inStep })
        XCTAssertEqual(try follow(outputs[150]).bpm, 126, "sent with the first reading that shows the new tempo")
        XCTAssertTrue(outputs[151...].allSatisfy { $0.beat == .inStep && $0.bpm == 126 })
        XCTAssertEqual(rig.timeline.bpm, 126)
        // The next beat of the grid falls where the timeline has it.
        let next = (position / 0.5).rounded(.up)
        let time = Rig.origin + 449.0 / 30 + (next * 0.5 - position) / 1.05
        XCTAssertLessThan(rig.timeline.error(place: Int(next) % 4, at: time), 0.0005)
    }

    // MARK: 6. A seek

    func testASeekSnapsThePlayheadAndRepinsTheBeat() throws {
        let track = map()
        var rig = Rig()
        for _ in 0..<45 { rig.update(deck(at: rig.elapsed), map: track) }
        XCTAssertEqual(rig.follows.count, 1)
        // 1.5 s in, the DJ jumps 29.3 s ahead: to 30.8 s, bar 16, between its beats 2 and 3.
        let time = rig.now
        let landed = rig.update(deck(at: 30.8), map: track)
        assertPlace(landed, bar: 16, beat: 2, part: .drop, toNext: nil)
        XCTAssertTrue(landed.playing)
        let pin = try follow(landed)
        XCTAssertEqual(pin.bpm, 120)
        XCTAssertEqual(pin.beatInBar, 3, "the nearest beat is the bar's third, at 31.0 s")
        XCTAssertEqual(pin.time, time + 0.2, accuracy: 1e-6, "no slide towards the new place: the reading is taken as it is")
        for step in 1...15 {
            let output = rig.update(deck(at: 30.8 + Double(step) / 30), map: track)
            XCTAssertEqual(output.beat, .inStep, "step \(step)")
            XCTAssertEqual(output.bar, 16)
        }
        XCTAssertEqual(rig.follows.count, 2)

        // Back again, to 4.3 s.
        let back = rig.update(deck(at: 4.3), map: track)
        assertPlace(back, bar: 3, beat: 1, part: .breakdown, toNext: 2)
        XCTAssertEqual(try follow(back).beatInBar, 2, "the nearest beat is at 4.5 s")
        XCTAssertEqual(rig.update(deck(at: 4.3 + 1.0 / 30), map: track).beat, .inStep)
    }

    func testASeekByWholeBarsLeavesTheTimelineAlone() {
        // 30 s at 120 BPM are 15 bars: the beat and its place in the bar are the same after the
        // jump, so there is nothing to correct. The playhead still snaps.
        let track = map()
        var rig = Rig()
        for _ in 0..<40 { rig.update(deck(at: rig.elapsed), map: track) }
        let landed = rig.update(deck(at: 40.0 / 30 + 30), map: track)
        assertPlace(landed, bar: 16, beat: 3, part: .drop, toNext: nil)
        XCTAssertEqual(landed.beat, .inStep)
        XCTAssertEqual(rig.follows.count, 1)
    }

    // MARK: 7. A pause

    /// Plays half a second from `start`, holds the deck for 1.5 s, then plays on.
    private func pause(from start: Double) -> (before: Output, held: [Output], resumed: Output) {
        let track = map()
        var rig = Rig()
        var before = rig.update(deck(at: start), map: track)
        for step in 1...15 { before = rig.update(deck(at: start + Double(step) / 30), map: track) }
        let held = (0..<45).map { _ in rig.update(deck(at: start + 0.5), map: track) }
        let resumed = rig.update(deck(at: start + 0.5 + 1.0 / 30), map: track)
        return (before, held, resumed)
    }

    func testAPauseInTheDropStepsDownToBreakdownAfterASecond() {
        let run = pause(from: 20.1)
        assertPlace(run.before, bar: 11, beat: 2, part: .drop, toNext: nil)
        // held[n] is n + 1 thirtieths of a second after the last move.
        for output in run.held[..<27] {
            XCTAssertTrue(output.playing, "under a second it may be a coarse reading")
            XCTAssertEqual(output.part, .drop)
            // A playhead that stands still is never compared with the timeline: from the first
            // reading that did not move, nothing is sent, so the timeline is not dragged back.
            XCTAssertEqual(output.beat, .ignore)
        }
        for output in run.held[32...] {
            XCTAssertFalse(output.playing)
            XCTAssertEqual(output.beat, .ignore, "the timeline keeps its tempo")
            assertPlace(output, bar: 11, beat: 2, part: .breakdown, toNext: nil)
            XCTAssertEqual(output.bpm, 120)
        }
        XCTAssertTrue(run.resumed.playing)
        XCTAssertEqual(run.resumed.part, .drop, "the bar's part again")
        XCTAssertNotEqual(run.resumed.beat, .ignore, "a beat decision is made")
    }

    /// The lights keep the tempo through a pause: the timeline is where it would have been without
    /// one, whether the deck stands for a third of a second (a cue tap) or for five.
    func testAPauseLeavesTheTimelineRunning() {
        let track = map()
        for heldTicks in [10, 150] {
            var rig = Rig()
            for step in 0...30 { rig.update(deck(at: 20 + Double(step) / 30), map: track) }
            let pinned = rig.timeline
            let before = rig.follows.count
            for _ in 0..<heldTicks { rig.update(deck(at: 21), map: track) }
            XCTAssertEqual(rig.follows.count, before, "nothing is pinned while the playhead stands for \(heldTicks) ticks")
            XCTAssertEqual(rig.timeline.beat(at: rig.now), pinned.beat(at: rig.now), accuracy: 1e-9)
        }
    }

    func testAPauseInTheBuildKeepsTheBuild() {
        let run = pause(from: 9.1)
        XCTAssertEqual(run.before.part, .build)
        XCTAssertTrue(run.held[..<27].allSatisfy { $0.playing && $0.part == .build })
        for output in run.held[32...] {
            XCTAssertFalse(output.playing)
            XCTAssertEqual(output.beat, .ignore)
            assertPlace(output, bar: 5, beat: 4, part: .build, toNext: 4)
        }
        XCTAssertEqual(run.resumed.part, .build)
        XCTAssertNotEqual(run.resumed.beat, .ignore)
        // And a breakdown stays a breakdown.
        let quiet = pause(from: 3.1)
        XCTAssertTrue(quiet.held[32...].allSatisfy { !$0.playing && $0.part == .breakdown })
    }

    // MARK: 8. No map

    func testPlayingWithoutAMapGivesTheTempoOnly() {
        let playingBlind = Output(beat: .ignore, playing: true, part: nil, bar: nil, beatInBar: nil, barsToNextPart: nil, bpm: 120)
        var rig = Rig()
        rig.update(deck(at: 20.1), map: nil)
        for step in 1...10 { XCTAssertEqual(rig.update(deck(at: 20.1 + Double(step) / 30), map: nil), playingBlind) }
        // A map without beats is no map.
        var empty = Rig()
        let beatless = RekordboxTrackMap(beats: [], bars: map().bars)
        empty.update(deck(at: 20.1), map: beatless)
        XCTAssertEqual(empty.update(deck(at: 20.1 + 1.0 / 30), map: beatless), playingBlind)

        // Losing the map does not change the last part: a pause after it still steps the Drop down.
        let track = map()
        var lost = Rig()
        for step in 0...10 { lost.update(deck(at: 20.1 + Double(step) / 30), map: track) }
        XCTAssertEqual(lost.update(deck(at: 20.1 + 11.0 / 30), map: nil), playingBlind)
        var last = playingBlind
        for _ in 0..<40 { last = lost.update(deck(at: 20.1 + 11.0 / 30), map: nil) }
        var stopped = playingBlind
        stopped.playing = false
        stopped.part = .breakdown
        XCTAssertEqual(last, stopped)
    }

    // MARK: 9. No deck

    func testNoDeckOrABrokenTempoIsIgnored() {
        let track = map()
        let nothing = Output(beat: .ignore, playing: false, part: nil, bar: nil, beatInBar: nil, barsToNextPart: nil, bpm: nil)
        let unloaded = RekordboxDeck(bpm: 0, positionSamples: 0, title: "", artist: "", analysisPath: "")
        XCTAssertTrue(unloaded.isEmpty)
        let tempos: [Double] = [0, 999, .nan, .infinity, -120, 19.9, 400.1]
        var broken: [RekordboxDeck?] = [nil, unloaded]
        for tempo in tempos { broken.append(deck(at: 9.2, bpm: tempo)) }
        for candidate in broken {
            var follower = RekordboxFollower()
            var asked = false
            for step in 0..<3 {
                var moving = candidate
                moving?.positionSamples += Int64(step) * 1470
                let output = follower.update(deck: moving, map: track, at: 5000 + Double(step) / 30, offsetMs: 0) { _ in
                    asked = true
                    return nil
                }
                XCTAssertEqual(output, nothing, "\(String(describing: candidate?.bpm)) BPM")
            }
            XCTAssertFalse(asked, "the timeline is not even read")
        }

        // After a Drop has played, losing the deck steps it down like a pause does.
        var rig = Rig()
        for step in 0...10 { rig.update(deck(at: 20.1 + Double(step) / 30), map: track) }
        var gone = nothing
        gone.part = .breakdown
        XCTAssertEqual(rig.update(nil, map: track), gone)
        XCTAssertEqual(rig.update(deck(at: 20.6, bpm: 999), map: track), gone)
        // The deck is back: the part is the bar's again, from the reading as it is.
        let back = rig.update(deck(at: 22.7), map: track)
        XCTAssertTrue(back.playing)
        assertPlace(back, bar: 12, beat: 2, part: .drop, toNext: nil)
    }

    // MARK: 10. Light timing

    /// The pin of the second reading of a deck 3.13 s into its track, with nothing to compare it
    /// with, and the times the timeline was read at.
    private func pin(offsetMs: Double) throws -> (follow: Follow, asked: [TimeInterval]) {
        let track = map()
        var follower = RekordboxFollower()
        var asked: [TimeInterval] = []
        _ = follower.update(deck: deck(at: 3.1), map: track, at: 5000, offsetMs: offsetMs) { time in
            asked.append(time)
            return nil
        }
        let output = follower.update(deck: deck(at: 3.1 + 1.0 / 30), map: track, at: 5000 + 1.0 / 30, offsetMs: offsetMs) { time in
            asked.append(time)
            return nil
        }
        return (try follow(output), asked)
    }

    func testLightTimingMovesThePinnedBeat() throws {
        // The nearest beat is the one at 3.0 s, which played 0.1 s before the first reading.
        let base = try pin(offsetMs: 0)
        XCTAssertEqual(base.follow, Follow(bpm: 120, beatInBar: 3, time: base.follow.time))
        XCTAssertEqual(base.follow.time, 4999.9, accuracy: 1e-6)
        XCTAssertEqual(base.asked, [base.follow.time], "the timeline is read once, at the time the beat is pinned to")

        let later = try pin(offsetMs: 50)
        XCTAssertEqual(later.follow.time, 4999.95, accuracy: 1e-6)
        XCTAssertEqual(later.asked, [later.follow.time])
        XCTAssertEqual(try pin(offsetMs: -30).follow.time, 4999.87, accuracy: 1e-6)
        XCTAssertEqual(try pin(offsetMs: 9999).follow.time, 5000.05, accuracy: 1e-6, "limited to +150 ms")
        XCTAssertEqual(try pin(offsetMs: -9999).follow.time, 4999.75, accuracy: 1e-6)
        XCTAssertEqual(try pin(offsetMs: .nan).follow.time, base.follow.time)
        XCTAssertEqual(try pin(offsetMs: .infinity).follow.time, base.follow.time)
    }

    func testLightTimingShiftsTheTimelineAgainstTheTrack() {
        let track = map()
        var rig = Rig()
        for _ in 0...300 { rig.update(deck(at: rig.elapsed), map: track, offsetMs: 60) }
        XCTAssertEqual(rig.follows.count, 1)
        // Lights later by 60 ms: the timeline's beats fall 60 ms after the track's.
        let worst = (1...19).map { rig.timeline.error(place: $0 % 4, at: Rig.origin + Double($0) * 0.5 + 0.060) }.max() ?? 1
        XCTAssertLessThan(worst, 0.0005)
    }

    // MARK: 11. Before the first beat

    func testBeforeTheFirstBeatTheFirstBeatIsPinnedAhead() throws {
        let track = map(firstBeatMs: 2000)
        var rig = Rig()
        rig.update(deck(at: 0.5), map: track)
        let time = rig.now
        let output = rig.update(deck(at: 0.5 + 1.0 / 30), map: track)
        XCTAssertTrue(output.playing)
        assertPlace(output, bar: nil, beat: nil, part: .breakdown, toNext: nil)
        let pin = try follow(output)
        XCTAssertEqual(pin.bpm, 120)
        XCTAssertEqual(pin.beatInBar, 1)
        XCTAssertEqual(pin.time, time + 2 - (0.5 + 1.0 / 30), accuracy: 1e-6, "when the first beat will play")
        // From there the timeline is in step, into the first bar.
        var last = output
        for step in 2...62 {
            last = rig.update(deck(at: 0.5 + Double(step) / 30), map: track)
            XCTAssertEqual(last.beat, .inStep, "step \(step)")
        }
        assertPlace(last, bar: 1, beat: 2, part: .breakdown, toNext: 4)  // 2.57 s: just past the grid's second beat
    }

    // MARK: 12. Reset

    func testResetForgetsTheLastPartAndThePlayhead() {
        let track = map()
        var rig = Rig()
        for step in 0...10 { rig.update(deck(at: 20.1 + Double(step) / 30), map: track) }
        // Without a reset another position is a move: the Drop goes on.
        var kept = rig
        XCTAssertTrue(kept.update(deck(at: 9.1), map: track).playing)

        rig.follower.reset()
        let first = rig.update(deck(at: 9.1), map: track)
        XCTAssertFalse(first.playing, "the first reading after a reset is no move")
        XCTAssertEqual(first.beat, .ignore)
        assertPlace(first, bar: 5, beat: 3, part: nil, toNext: 4)
        // A pause right after it: still nothing to play, not the old Drop stepped down.
        for _ in 0..<40 { XCTAssertNil(rig.update(deck(at: 9.1), map: track).part) }
        let moving = rig.update(deck(at: 9.1 + 1.0 / 30), map: track)
        XCTAssertTrue(moving.playing)
        XCTAssertEqual(moving.part, .build)
        XCTAssertNotEqual(moving.beat, .ignore)
    }

    // MARK: 13. A map without bars

    func testAMapWithoutBarsStillPinsBeats() throws {
        let track = map(withBars: false)
        var rig = Rig()
        var outputs: [Output] = []
        for _ in 0...90 { outputs.append(rig.update(deck(at: 20.1 + rig.elapsed), map: track)) }
        let first = try follow(outputs[1])
        XCTAssertEqual(first.bpm, 120)
        XCTAssertEqual(first.beatInBar, 1, "20.0 s is beat 40: the first of a bar by the grid's own numbers")
        XCTAssertTrue(outputs[2...].allSatisfy { $0.beat == .inStep })
        for output in outputs[1...] {
            XCTAssertEqual(output.part, .breakdown)
            XCTAssertNil(output.bar)
            XCTAssertNil(output.barsToNextPart)
        }
        XCTAssertEqual(outputs[1].beatInBar, 1)
        XCTAssertEqual(outputs[30].beatInBar, 3, "21.1 s")
    }

    // MARK: 14. A grid that changes tempo

    func testAGridThatChangesTempoIsFollowedAtSpeedOne() throws {
        let track = mapWithTempoChange()
        var rig = Rig()
        var outputs: [Output] = []
        // From 12.01 s: 3.99 s of the 120 half, then the 140 half. The deck shows the grid's tempo.
        for _ in 0...300 {
            var reading = deck(at: 12.01 + rig.elapsed)
            if reading.positionMs >= 16_000 { reading.bpm = 140 }
            outputs.append(rig.update(reading, map: track))
        }
        XCTAssertEqual(rig.follows.count, 2, "the first pin and one at the change: \(rig.follows)")
        XCTAssertEqual(rig.follows[0].bpm, 120)
        // Tick 120 is 16.01 s into the track: the first reading in the 140 half.
        XCTAssertTrue(outputs[2..<120].allSatisfy { $0.beat == .inStep && $0.bpm == 120 })
        let change = try follow(outputs[120])
        XCTAssertEqual(change, Follow(bpm: 140, beatInBar: 1, time: change.time))
        // Speed 1: the beat at 16.0 s is pinned where it played, 3.99 s after the first reading.
        XCTAssertEqual(change.time, Rig.origin + 3.99, accuracy: 1e-6)
        XCTAssertTrue(outputs[121...].allSatisfy { $0.beat == .inStep && $0.bpm == 140 })
        // The beats of the 140 half lie on the timeline's.
        let worst = (1...12).map { rig.timeline.error(place: $0 % 4, at: Rig.origin + 3.99 + Double($0) * 60 / 140) }.max() ?? 1
        XCTAssertLessThan(worst, 0.0005)

        XCTAssertEqual(RekordboxFollower.speed(deckBpm: 120, map: track, atMs: 15_999), 1)
        XCTAssertEqual(RekordboxFollower.speed(deckBpm: 140, map: track, atMs: 16_000), 1)
        XCTAssertEqual(RekordboxFollower.speed(deckBpm: 147, map: track, atMs: 20_000), 1.05, accuracy: 1e-12)
    }

    // MARK: Limits

    func testSpeedIsTheDeckAgainstItsGridWithinLimits() {
        let track = mapWithTempoChange()
        XCTAssertEqual(RekordboxFollower.speed(deckBpm: 129.6, map: track, atMs: 4000), 1.08, accuracy: 1e-12)
        // Outside the grid its first and its last tempo count.
        XCTAssertEqual(RekordboxFollower.speed(deckBpm: 126, map: track, atMs: -5000), 1.05, accuracy: 1e-12)
        XCTAssertEqual(RekordboxFollower.speed(deckBpm: 126, map: track, atMs: 900_000), 0.9, accuracy: 1e-12)
        // Limited to a quarter and four times.
        XCTAssertEqual(RekordboxFollower.speed(deckBpm: 20, map: track, atMs: 4000), 0.25)
        XCTAssertEqual(RekordboxFollower.speed(deckBpm: 400, map: map(bpm: 60), atMs: 4000), 4)
        // Nothing to compare with: normal speed.
        XCTAssertEqual(RekordboxFollower.speed(deckBpm: 126, map: nil, atMs: 4000), 1)
        XCTAssertEqual(RekordboxFollower.speed(deckBpm: 126, map: RekordboxTrackMap(beats: [], bars: []), atMs: 4000), 1)
        let still = RekordboxTrackMap(beats: [RekordboxBeat(numberInBar: 1, bpm: 0, timeMs: 0)], bars: [])
        XCTAssertEqual(RekordboxFollower.speed(deckBpm: 126, map: still, atMs: 4000), 1)
        XCTAssertEqual(RekordboxFollower.speed(deckBpm: 126, map: track, atMs: .nan), 1)
    }

    func testPastTheEndOfTheGridTheTimelineRunsOn() throws {
        // The grid's last beat is at 31.5 s. The deck plays from 31.0 s to 34 s.
        let track = map()
        var rig = Rig()
        var outputs: [Output] = []
        for _ in 0...90 { outputs.append(rig.update(deck(at: 31.01 + rig.elapsed), map: track)) }
        XCTAssertEqual(rig.follows.count, 1)
        XCTAssertTrue(outputs[2...].allSatisfy { $0.beat == .inStep })
        assertPlace(try XCTUnwrap(outputs.last), bar: 16, beat: 4, part: .drop, toNext: nil)
        // A position far beyond anything a track holds does not trap.
        var far = deck(at: 34)
        far.positionSamples = .max
        XCTAssertEqual(rig.update(far, map: track).bar, 16)
        far.positionSamples = .min
        XCTAssertNil(rig.update(far, map: track).bar)
    }

    func testClockValuesThatAreNotNumbersDoNotTrap() {
        let track = map()
        var follower = RekordboxFollower()
        var position = 9.0
        let times: [TimeInterval] = [5000, .nan, 5000.1, .infinity, 5000.2, -.infinity, 5000.3, 5000.4]
        for time in times {
            position += 0.03
            let output = follower.update(deck: deck(at: position), map: track, at: time, offsetMs: 0) { _ in
                AudioBeatFollower.LinkReading(bpm: .nan, beat: .nan)
            }
            XCTAssertEqual(output.bar, 5, "host time \(time)")
        }
    }

    func testConstantsAreDocumentedValues() {
        XCTAssertEqual(RekordboxFollower.pausedAfter, 1.0)
        XCTAssertEqual(RekordboxFollower.jumpMs, 60.0)
        XCTAssertEqual(RekordboxFollower.carryFor, 0.1)
        XCTAssertEqual(RekordboxFollower.smoothing, 0.15)
        XCTAssertEqual(RekordboxFollower.phaseTolerance, 0.015)
        XCTAssertEqual(RekordboxFollower.tempoTolerance, AudioBeatFollower.tempoTolerance)
        XCTAssertEqual(RekordboxFollower.tempoTolerance, 0.05)
        XCTAssertEqual(RekordboxFollower.speedRange, 0.25...4)
    }
}
