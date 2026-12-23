import XCTest
@testable import SidechainTempo

/// Synthetic drum audio for the beat analyser tests (and `AudioBeatFollowerTests`). Deterministic:
/// the noise comes from a fixed linear congruential generator, so every run renders the same samples.
struct DrumSynth {
    static let sampleRate = 44_100.0
    private(set) var samples: [Float]
    private var seed: UInt32 = 0x1234_5678

    init(seconds: Double) {
        samples = [Float](repeating: 0, count: Int(seconds * Self.sampleRate))
    }

    private mutating func noise() -> Float {
        seed = seed &* 1_664_525 &+ 1_013_904_223
        return Float(Int32(bitPattern: seed)) / Float(Int32.max)
    }

    /// Sine sweep 130 → 50 Hz with a fast decay: the body of a kick drum.
    mutating func kick(at time: Double, gain: Float = 0.8) {
        let start = Int((time * Self.sampleRate).rounded())
        let length = Int(0.22 * Self.sampleRate)
        var phase = 0.0
        for i in 0..<length where start + i >= 0 && start + i < samples.count {
            let t = Double(i) / Self.sampleRate
            let frequency = 50 + 80 * exp(-t / 0.03)
            phase += 2 * Double.pi * frequency / Self.sampleRate
            let envelope = exp(-t / 0.07)
            samples[start + i] += gain * Float(sin(phase) * envelope)
        }
    }

    /// Noise burst with a 190 Hz body.
    mutating func snare(at time: Double, gain: Float = 0.5) {
        let start = Int((time * Self.sampleRate).rounded())
        let length = Int(0.18 * Self.sampleRate)
        for i in 0..<length where start + i >= 0 && start + i < samples.count {
            let t = Double(i) / Self.sampleRate
            let body = Float(sin(2 * Double.pi * 190 * t) * exp(-t / 0.05)) * 0.5
            let rattle = noise() * Float(exp(-t / 0.06))
            samples[start + i] += gain * (body + rattle)
        }
    }

    /// Very short bright noise burst (first difference of noise = crude high-pass).
    mutating func hat(at time: Double, gain: Float = 0.15) {
        let start = Int((time * Self.sampleRate).rounded())
        let length = Int(0.03 * Self.sampleRate)
        var previous: Float = 0
        for i in 0..<length where start + i >= 0 && start + i < samples.count {
            let t = Double(i) / Self.sampleRate
            let white = noise()
            samples[start + i] += gain * (white - previous) * 0.5 * Float(exp(-t / 0.008))
            previous = white
        }
    }

    /// Sustained sub-bass tone between two times.
    mutating func sub(from: Double, to: Double, frequency: Double = 45, gain: Float = 0.35) {
        let start = max(0, Int(from * Self.sampleRate))
        let end = min(samples.count, Int(to * Self.sampleRate))
        guard start < end else { return }
        for i in start..<end {
            samples[i] += gain * Float(sin(2 * Double.pi * frequency * Double(i) / Self.sampleRate))
        }
    }

    /// Noise that grows from nothing to `gain`: the sweep before a drop.
    mutating func riser(from: Double, to: Double, gain: Float) {
        let start = max(0, Int(from * Self.sampleRate))
        let end = min(samples.count, Int(to * Self.sampleRate))
        guard start < end else { return }
        for i in start..<end {
            let progress = Float(i - start) / Float(end - start)
            samples[i] += gain * progress * progress * noise()
        }
    }

    mutating func whiteNoise(gain: Float = 0.3) {
        for i in samples.indices { samples[i] += gain * noise() }
    }

    /// Beat times from `start` to `end` at `bpm`.
    static func beats(bpm: Double, from start: Double, to end: Double) -> [Double] {
        var out: [Double] = []
        var t = start
        while t < end { out.append(t); t += 60 / bpm }
        return out
    }

    /// Kick on every beat, closed hat on every off-beat.
    static func fourOnTheFloor(bpm: Double, seconds: Double, first: Double = 0.1) -> (samples: [Float], beats: [Double]) {
        var synth = DrumSynth(seconds: seconds)
        let beats = Self.beats(bpm: bpm, from: first, to: seconds)
        for beat in beats {
            synth.kick(at: beat)
            synth.hat(at: beat + 30 / bpm)
        }
        return (synth.samples, beats)
    }

    /// Half-time dubstep: kick on 1, snare on 3, hats on every eighth.
    mutating func halfTime(beats: [Double], bpm: Double, firstIndex: Int = 0) {
        for (offset, beat) in beats.enumerated() {
            switch (firstIndex + offset) % 4 {
            case 0: kick(at: beat)
            case 2: snare(at: beat)
            default: break
            }
            hat(at: beat)
            hat(at: beat + 30 / bpm)
        }
    }

    static func halfTime(bpm: Double, seconds: Double, first: Double = 0.1) -> (samples: [Float], beats: [Double]) {
        var synth = DrumSynth(seconds: seconds)
        let beats = Self.beats(bpm: bpm, from: first, to: seconds)
        synth.halfTime(beats: beats, bpm: bpm)
        return (synth.samples, beats)
    }
}

final class AudioBeatTests: XCTestCase {
    private let sampleRate = DrumSynth.sampleRate

    /// Feeds `samples` in buffers of `chunk` samples; buffer times come from the sample position.
    @discardableResult
    private func feed(
        _ analyzer: inout AudioBeatAnalyzer, _ samples: [Float], chunk: Int = 512, startSample: Int = 0, origin: TimeInterval = 0
    ) -> [AudioBeatEvent] {
        var events: [AudioBeatEvent] = []
        var index = 0
        while index < samples.count {
            let end = min(index + chunk, samples.count)
            let time = origin + Double(startSample + index) / sampleRate
            events += analyzer.process(Array(samples[index..<end]), at: time)
            index = end
        }
        return events
    }

    /// Largest distance from an event to the nearest time in `truth`, for events after `after`.
    private func worstError(_ events: [AudioBeatEvent], truth: [Double], after: Double) -> (worst: Double, mean: Double, count: Int) {
        var worst = 0.0
        var sum = 0.0
        var count = 0
        for event in events where event.time >= after {
            let nearest = truth.min { abs($0 - event.time) < abs($1 - event.time) } ?? .infinity
            worst = max(worst, abs(event.time - nearest))
            sum += event.time - nearest
            count += 1
        }
        return (worst, count > 0 ? sum / Double(count) : 0, count)
    }

    // 1
    func testFourOnTheFloorAt128LocksWithinEightSeconds() throws {
        let (samples, _) = DrumSynth.fourOnTheFloor(bpm: 128, seconds: 8)
        var analyzer = AudioBeatAnalyzer(sampleRate: sampleRate)
        XCTAssertNil(analyzer.status.bpm, "no tempo before any audio")
        XCTAssertFalse(analyzer.status.locked)
        feed(&analyzer, samples)
        XCTAssertEqual(try XCTUnwrap(analyzer.status.bpm), 128, accuracy: 1)
        XCTAssertTrue(analyzer.status.locked)
    }

    // 2
    func testHalfTimeDubstepResolvesTo140Not70() throws {
        let (samples, beats) = DrumSynth.halfTime(bpm: 140, seconds: 16)
        var analyzer = AudioBeatAnalyzer(sampleRate: sampleRate)
        let events = feed(&analyzer, samples)
        XCTAssertEqual(try XCTUnwrap(analyzer.status.bpm), 140, accuracy: 1.5)
        XCTAssertTrue(analyzer.status.locked)
        // Beats land on the quarter-note grid (kick, hat, snare, hat), not between.
        let error = worstError(events, truth: beats, after: 8)
        XCTAssertGreaterThan(error.count, 15)
        XCTAssertLessThan(error.worst, 0.025)
    }

    // 3
    func testBeatTimesLandOnTheKicksAfterLock() {
        let (samples, beats) = DrumSynth.fourOnTheFloor(bpm: 128, seconds: 24)
        var analyzer = AudioBeatAnalyzer(sampleRate: sampleRate)
        let events = feed(&analyzer, samples)
        let late = events.filter { $0.time >= 8 }
        let error = worstError(events, truth: beats, after: 8)
        XCTAssertLessThan(error.worst, 0.025)
        // One event per beat: 16 s at 128 BPM is 34 beats; consecutive indices, even spacing.
        XCTAssertEqual(Double(late.count), 16 * 128 / 60, accuracy: 1.5)
        for (a, b) in zip(late, late.dropFirst()) {
            XCTAssertEqual(b.beatIndex, a.beatIndex + 1)
            XCTAssertEqual(b.time - a.time, 60.0 / 128, accuracy: 0.02)
            XCTAssertEqual(b.bpm, 128, accuracy: 1)
        }
    }

    // 4
    func testFollowsATempoChangeFrom140To150WithinTenSeconds() throws {
        let changeAt = 14.0
        var synth = DrumSynth(seconds: changeAt + 10)
        let before = DrumSynth.beats(bpm: 140, from: 0.1, to: changeAt)
        let firstAfter = (before.last ?? 0) + 60.0 / 140
        let after = DrumSynth.beats(bpm: 150, from: firstAfter, to: changeAt + 10)
        synth.halfTime(beats: before, bpm: 140)
        synth.halfTime(beats: after, bpm: 150, firstIndex: before.count)
        var analyzer = AudioBeatAnalyzer(sampleRate: sampleRate)
        let split = Int(changeAt * sampleRate)
        feed(&analyzer, Array(synth.samples[..<split]))
        XCTAssertEqual(try XCTUnwrap(analyzer.status.bpm), 140, accuracy: 1.5)
        feed(&analyzer, Array(synth.samples[split...]), startSample: split)
        XCTAssertEqual(try XCTUnwrap(analyzer.status.bpm), 150, accuracy: 1.5)
    }

    // 5
    func testSilenceAfterLockCoastsAtTheLastTempo() throws {
        let (music, _) = DrumSynth.fourOnTheFloor(bpm: 128, seconds: 12)
        var analyzer = AudioBeatAnalyzer(sampleRate: sampleRate)
        feed(&analyzer, music)
        XCTAssertTrue(analyzer.status.locked)
        XCTAssertGreaterThan(analyzer.status.energy, 0.7)
        let silence = [Float](repeating: 0, count: Int(8 * sampleRate))
        let events = feed(&analyzer, silence, startSample: music.count)
        XCTAssertEqual(Double(events.count), 8 * 128 / 60, accuracy: 1.5, "beats keep coming")
        for (a, b) in zip(events, events.dropFirst()) {
            XCTAssertEqual(b.time - a.time, 60.0 / 128, accuracy: 0.01)
            XCTAssertEqual(b.beatIndex, a.beatIndex + 1)
        }
        XCTAssertEqual(try XCTUnwrap(analyzer.status.bpm), 128, accuracy: 1)
        XCTAssertLessThan(analyzer.status.energy, 0.2)
        XCTAssertLessThan(analyzer.status.level, 0.01)
    }

    // 6
    func testWhiteNoiseNeverLocks() {
        var synth = DrumSynth(seconds: 20)
        synth.whiteNoise()
        var analyzer = AudioBeatAnalyzer(sampleRate: sampleRate)
        var everLocked = false
        var foundTempo = false
        var index = 0
        while index < synth.samples.count {
            let end = min(index + 4096, synth.samples.count)
            let events = analyzer.process(Array(synth.samples[index..<end]), at: Double(index) / sampleRate)
            everLocked = everLocked || analyzer.status.locked
            foundTempo = foundTempo || analyzer.status.bpm != nil || !events.isEmpty
            index = end
        }
        XCTAssertFalse(everLocked)
        XCTAssertFalse(foundTempo, "noise has no tempo and produces no beats")
        XCTAssertFalse(analyzer.status.locked)
        XCTAssertGreaterThan(analyzer.status.level, 0.2, "the meter still shows the noise")
    }

    // 7
    func testBufferSizeDoesNotChangeTheResult() throws {
        let (samples, _) = DrumSynth.halfTime(bpm: 140, seconds: 12)
        var results: [(bpm: Double, events: [AudioBeatEvent])] = []
        for chunk in [256, 512, 4096, 441, 1000] {
            var analyzer = AudioBeatAnalyzer(sampleRate: sampleRate)
            let events = feed(&analyzer, samples, chunk: chunk)
            results.append((try XCTUnwrap(analyzer.status.bpm), events))
        }
        let reference = results[0]
        for result in results.dropFirst() {
            XCTAssertEqual(result.bpm, reference.bpm, accuracy: 0.5)
            XCTAssertEqual(result.events.count, reference.events.count)
            for (a, b) in zip(result.events, reference.events) {
                XCTAssertEqual(a.time, b.time, accuracy: 0.001)
                XCTAssertEqual(a.beatIndex, b.beatIndex)
            }
        }
    }

    // 8
    func testEnergyFollowsTheBass() {
        // 10 s of kicks over a sub-bass, then 6 s with hats only.
        var synth = DrumSynth(seconds: 16)
        let beats = DrumSynth.beats(bpm: 140, from: 0.1, to: 16)
        for beat in beats {
            if beat < 10 { synth.kick(at: beat) }
            synth.hat(at: beat)
            synth.hat(at: beat + 30.0 / 140)
        }
        synth.sub(from: 0, to: 10)
        var analyzer = AudioBeatAnalyzer(sampleRate: sampleRate)
        let split = Int(10 * sampleRate)
        feed(&analyzer, Array(synth.samples[..<split]))
        XCTAssertGreaterThan(analyzer.status.energy, 0.7)
        XCTAssertLessThanOrEqual(analyzer.status.energy, 1)
        feed(&analyzer, Array(synth.samples[split...]), startSample: split)
        XCTAssertLessThan(analyzer.status.energy, 0.3)
        XCTAssertGreaterThanOrEqual(analyzer.status.energy, 0)
    }

    // 9
    func testThirtySecondsProcessFastInADebugBuild() {
        let (samples, _) = DrumSynth.halfTime(bpm: 140, seconds: 30)
        var analyzer = AudioBeatAnalyzer(sampleRate: sampleRate)
        let buffers = stride(from: 0, to: samples.count, by: 512).map { Array(samples[$0..<min($0 + 512, samples.count)]) }
        let start = ProcessInfo.processInfo.systemUptime
        var worst = 0.0
        for (index, buffer) in buffers.enumerated() {
            let before = ProcessInfo.processInfo.systemUptime
            _ = analyzer.process(buffer, at: Double(index * 512) / sampleRate)
            worst = max(worst, ProcessInfo.processInfo.systemUptime - before)
        }
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        print("AudioBeatAnalyzer: 30 s of audio in \(elapsed) s, worst call \(worst * 1000) ms over \(buffers.count) calls")
        XCTAssertLessThan(elapsed, 1.5, "30 s of audio must process in well under 3 s")
        XCTAssertLessThan(worst, 0.05, "one call must stay far below a buffer period even when it re-estimates the tempo")
    }

    // Beyond the plan's list.

    func testFollowsASmallFaderMoveWithinSeconds() throws {
        // 140 → 143 BPM, as when nudging the tempo fader.
        let changeAt = 12.0
        var synth = DrumSynth(seconds: changeAt + 8)
        let before = DrumSynth.beats(bpm: 140, from: 0.1, to: changeAt)
        let after = DrumSynth.beats(bpm: 143, from: (before.last ?? 0) + 60.0 / 140, to: changeAt + 8)
        synth.halfTime(beats: before, bpm: 140)
        synth.halfTime(beats: after, bpm: 143, firstIndex: before.count)
        var analyzer = AudioBeatAnalyzer(sampleRate: sampleRate)
        let split = Int((changeAt + 6) * sampleRate)
        feed(&analyzer, Array(synth.samples[..<split]))
        XCTAssertEqual(try XCTUnwrap(analyzer.status.bpm), 143, accuracy: 1, "tracked 6 s after the move")
        let events = feed(&analyzer, Array(synth.samples[split...]), startSample: split)
        XCTAssertTrue(analyzer.status.locked)
        XCTAssertLessThan(worstError(events, truth: after, after: 0).worst, 0.025)
    }

    func testBeatTimesAreOnTheCallersClock() {
        // The first buffer's time is arbitrary (mach host time in the app).
        let (samples, beats) = DrumSynth.fourOnTheFloor(bpm: 128, seconds: 14)
        var analyzer = AudioBeatAnalyzer(sampleRate: sampleRate)
        let origin = 86_400.25
        let events = feed(&analyzer, samples, chunk: 1024, origin: origin)
        let error = worstError(events, truth: beats.map { $0 + origin }, after: origin + 8)
        XCTAssertGreaterThan(error.count, 10)
        XCTAssertLessThan(error.worst, 0.025)
    }

    func testDrumAndBassAt174() throws {
        // Two-step: kick on 1 and the "and" of 3, snare on 2 and 4, hats on eighths.
        var synth = DrumSynth(seconds: 14)
        let beats = DrumSynth.beats(bpm: 174, from: 0.1, to: 14)
        for (index, beat) in beats.enumerated() {
            switch index % 4 {
            case 0: synth.kick(at: beat)
            case 1, 3: synth.snare(at: beat)
            default: synth.kick(at: beat + 30.0 / 174)
            }
            synth.hat(at: beat)
            synth.hat(at: beat + 30.0 / 174)
        }
        var analyzer = AudioBeatAnalyzer(sampleRate: sampleRate)
        let events = feed(&analyzer, synth.samples)
        XCTAssertEqual(try XCTUnwrap(analyzer.status.bpm), 174, accuracy: 1.5)
        XCTAssertTrue(analyzer.status.locked)
        XCTAssertLessThan(worstError(events, truth: beats, after: 8).worst, 0.025)
    }

    func testASustainedSubBassDoesNotHideTheBeat() throws {
        var synth = DrumSynth(seconds: 14)
        let beats = DrumSynth.beats(bpm: 145, from: 0.1, to: 14)
        synth.halfTime(beats: beats, bpm: 145)
        synth.sub(from: 0, to: 14, frequency: 43, gain: 0.3)
        var analyzer = AudioBeatAnalyzer(sampleRate: sampleRate)
        feed(&analyzer, synth.samples)
        XCTAssertEqual(try XCTUnwrap(analyzer.status.bpm), 145, accuracy: 1.5)
        XCTAssertTrue(analyzer.status.locked)
    }

    func testASubBassToneAloneIsNotABeat() {
        var synth = DrumSynth(seconds: 16)
        synth.sub(from: 0, to: 16, frequency: 45, gain: 0.5)
        var analyzer = AudioBeatAnalyzer(sampleRate: sampleRate)
        let events = feed(&analyzer, synth.samples)
        XCTAssertFalse(analyzer.status.locked)
        XCTAssertNil(analyzer.status.bpm)
        XCTAssertEqual(events, [])
    }

    func testOtherSampleRatesAndQuietInput() throws {
        // 48 kHz, and 30 dB quieter than the other tests: the analysis is level-independent.
        let (source, _) = DrumSynth.fourOnTheFloor(bpm: 126, seconds: 10)
        // Resample 44.1 → 48 kHz by linear interpolation (good enough for drums).
        let ratio = 44_100.0 / 48_000.0
        let count = Int(Double(source.count) / ratio) - 1
        var samples = [Float](repeating: 0, count: count)
        for i in 0..<count {
            let position = Double(i) * ratio
            let base = Int(position)
            let fraction = Float(position - Double(base))
            samples[i] = (source[base] * (1 - fraction) + source[base + 1] * fraction) * 0.03
        }
        var analyzer = AudioBeatAnalyzer(sampleRate: 48_000)
        var index = 0
        while index < samples.count {
            let end = min(index + 480, samples.count)
            _ = analyzer.process(Array(samples[index..<end]), at: Double(index) / 48_000)
            index = end
        }
        XCTAssertEqual(try XCTUnwrap(analyzer.status.bpm), 126, accuracy: 1)
        XCTAssertTrue(analyzer.status.locked)
    }

    func testResetForgetsEverything() {
        let (samples, _) = DrumSynth.fourOnTheFloor(bpm: 128, seconds: 10)
        var analyzer = AudioBeatAnalyzer(sampleRate: sampleRate)
        let first = feed(&analyzer, samples)
        XCTAssertNotNil(analyzer.status.bpm)
        analyzer.reset()
        XCTAssertEqual(analyzer.status, AudioAnalysisStatus(bpm: nil, locked: false, level: 0, energy: 0))
        let second = feed(&analyzer, samples)
        XCTAssertEqual(first, second, "after reset the analyser behaves like a new one")
        XCTAssertEqual(second.first?.beatIndex, 0)
    }

    func testEmptyAndBrokenInputIsHarmless() throws {
        var analyzer = AudioBeatAnalyzer(sampleRate: sampleRate)
        XCTAssertEqual(analyzer.process([], at: 0), [])
        XCTAssertEqual(analyzer.process([.nan, .infinity, -.infinity, 0.5], at: 0), [])
        let (samples, _) = DrumSynth.fourOnTheFloor(bpm: 128, seconds: 10)
        feed(&analyzer, samples, startSample: 4)
        XCTAssertEqual(try XCTUnwrap(analyzer.status.bpm), 128, accuracy: 1, "a NaN does not poison the filters")
        XCTAssertTrue(analyzer.status.level.isFinite)
        XCTAssertTrue(analyzer.status.energy.isFinite)
    }

    // Holding the grid.

    /// Feeds `samples` and returns the beats, the times at which `locked` was false, and the
    /// range of tempos reported, all from `after` on.
    private func observe(
        _ analyzer: inout AudioBeatAnalyzer, _ samples: [Float], after: Double
    ) -> (events: [AudioBeatEvent], unlocked: [Double], bpm: ClosedRange<Double>) {
        var events: [AudioBeatEvent] = []
        var unlocked: [Double] = []
        var lowest = Double.infinity
        var highest = -Double.infinity
        var index = 0
        while index < samples.count {
            let end = min(index + 512, samples.count)
            events += analyzer.process(Array(samples[index..<end]), at: Double(index) / sampleRate)
            let time = Double(end) / sampleRate
            if time >= after {
                if !analyzer.status.locked { unlocked.append(time) }
                if let bpm = analyzer.status.bpm {
                    lowest = min(lowest, bpm)
                    highest = max(highest, bpm)
                }
            }
            index = end
        }
        return (events.filter { $0.time >= after }, unlocked, lowest...max(lowest, highest))
    }

    /// Distance of every event from a grid of `bpm` through `anchor`: the largest, in seconds.
    private func worstGridError(_ events: [AudioBeatEvent], bpm: Double, anchor: Double) -> Double {
        let period = 60 / bpm
        var worst = 0.0
        for event in events {
            let beats = (event.time - anchor) / period
            worst = max(worst, abs(beats - beats.rounded()) * period)
        }
        return worst
    }

    /// Loud hits that belong to no grid: snares and kicks at irregular places between the beats.
    private func scatter(_ synth: inout DrumSynth, from start: Double, to end: Double, bpm: Double, anchor: Double) {
        let period = 60 / bpm
        let places: [Double] = [0.31, 1.64, 2.42, 4.71, 5.28, 7.6, 8.37, 10.69, 11.45, 13.3, 14.72, 16.36]
        var bar = ((start - anchor) / period / 16).rounded(.up) * 16
        while anchor + bar * period < end {
            for (index, place) in places.enumerated() {
                let time = anchor + (bar + place) * period
                guard time >= start, time < end else { continue }
                if index % 3 == 0 { synth.kick(at: time, gain: 0.7) } else { synth.snare(at: time, gain: 0.45) }
            }
            bar += 16
        }
    }

    func testAFillARiserAndSilenceDoNotMoveTheGrid() {
        // 20 s of beat, a 4 s fill of off-grid hits under a noise riser, 6 s of silence, then the
        // beat again where it would have been.
        let bpm = 140.0
        let anchor = 0.1
        var synth = DrumSynth(seconds: 42)
        let beats = DrumSynth.beats(bpm: bpm, from: anchor, to: 42)
        let first = beats.filter { $0 < 20 }
        let returning = beats.filter { $0 >= 30 }
        synth.halfTime(beats: first, bpm: bpm)
        synth.halfTime(beats: returning, bpm: bpm, firstIndex: first.count + beats.filter { $0 >= 20 && $0 < 30 }.count)
        scatter(&synth, from: 20, to: 24, bpm: bpm, anchor: anchor)
        synth.riser(from: 20, to: 24, gain: 0.3)
        var analyzer = AudioBeatAnalyzer(sampleRate: sampleRate)
        let seen = observe(&analyzer, synth.samples, after: 8)
        XCTAssertLessThan(worstGridError(seen.events, bpm: bpm, anchor: anchor), 0.025)
        XCTAssertEqual(seen.unlocked, [], "the grid stays trusted through the fill and the silence")
        XCTAssertEqual(Double(seen.events.count), 34 * bpm / 60, accuracy: 1.5, "one beat per beat, also while holding")
        for (a, b) in zip(seen.events, seen.events.dropFirst()) { XCTAssertEqual(b.beatIndex, a.beatIndex + 1) }
        XCTAssertGreaterThan(seen.bpm.lowerBound, bpm - 0.3)
        XCTAssertLessThan(seen.bpm.upperBound, bpm + 0.3)
    }

    func testScatteredHitsDoNotDragAHeldGrid() {
        // The drums stop and 16 s of loud hits at irregular places follow: nothing to follow.
        let bpm = 128.0
        let anchor = 0.1
        var synth = DrumSynth(seconds: 40)
        let beats = DrumSynth.beats(bpm: bpm, from: anchor, to: 40)
        for beat in beats where beat < 16 || beat >= 32 {
            synth.kick(at: beat)
            synth.hat(at: beat + 30 / bpm)
        }
        scatter(&synth, from: 16, to: 32, bpm: bpm, anchor: anchor)
        var analyzer = AudioBeatAnalyzer(sampleRate: sampleRate)
        let seen = observe(&analyzer, synth.samples, after: 8)
        XCTAssertLessThan(worstGridError(seen.events, bpm: bpm, anchor: anchor), 0.025)
        XCTAssertEqual(seen.unlocked, [])
    }

    func testAPhaseJumpIsFoundWithinSeconds() {
        // Same tempo, but the music restarts a third or half a beat later (a cue jump, a new track).
        for (shift, fourOnTheFloor) in [(1.0 / 3, false), (0.5, false), (1.0 / 3, true), (0.5, true)] {
            let bpm = 140.0
            let period = 60 / bpm
            let jumpAt = 16.0
            var synth = DrumSynth(seconds: jumpAt + 10)
            let before = DrumSynth.beats(bpm: bpm, from: 0.1, to: jumpAt - 0.2)
            let newAnchor = 0.1 + (Double(before.count) + shift) * period
            let after = DrumSynth.beats(bpm: bpm, from: newAnchor, to: jumpAt + 10)
            if fourOnTheFloor {
                for beat in before + after {
                    synth.kick(at: beat)
                    synth.hat(at: beat + period / 2)
                }
            } else {
                synth.halfTime(beats: before, bpm: bpm)
                synth.halfTime(beats: after, bpm: bpm)
            }
            var analyzer = AudioBeatAnalyzer(sampleRate: sampleRate)
            let split = Int((jumpAt + 4) * sampleRate)
            _ = observe(&analyzer, Array(synth.samples[..<split]), after: 0)
            var late: [AudioBeatEvent] = []
            var unlocked = 0
            var index = split
            while index < synth.samples.count {
                let end = min(index + 512, synth.samples.count)
                late += analyzer.process(Array(synth.samples[index..<end]), at: Double(index) / sampleRate)
                if !analyzer.status.locked { unlocked += 1 }
                index = end
            }
            let what = "jump of \(shift) beat, four on the floor: \(fourOnTheFloor)"
            XCTAssertEqual(unlocked, 0, "locked from 4 s after a \(what)")
            XCTAssertGreaterThan(late.count, 8)
            XCTAssertLessThan(worstGridError(late, bpm: bpm, anchor: newAnchor), 0.025, "on the new grid 4 s after a \(what)")
        }
    }

    func testTheLockIsGivenUpAfterALongHoldAndFoundAgain() {
        // 128 beats without any confirmation is the limit (55 s at 140 BPM).
        let bpm = 140.0
        var synth = DrumSynth(seconds: 90)
        let beats = DrumSynth.beats(bpm: bpm, from: 0.1, to: 90)
        synth.halfTime(beats: beats.filter { $0 < 14 }, bpm: bpm)
        // The music comes back a third of a beat off the old grid.
        let again = DrumSynth.beats(bpm: bpm, from: 78 + 0.14, to: 90)
        synth.halfTime(beats: again, bpm: bpm)
        var analyzer = AudioBeatAnalyzer(sampleRate: sampleRate)
        var lockedAt: [Double: Bool] = [:]
        var index = 0
        var events: [AudioBeatEvent] = []
        while index < synth.samples.count {
            let end = min(index + 512, synth.samples.count)
            events += analyzer.process(Array(synth.samples[index..<end]), at: Double(index) / sampleRate)
            lockedAt[(Double(end) / sampleRate).rounded()] = analyzer.status.locked
            index = end
        }
        XCTAssertEqual(lockedAt[13], true)
        XCTAssertEqual(lockedAt[40], true, "26 s into the silence the grid is still trusted")
        XCTAssertEqual(lockedAt[64], true, "50 s into the silence")
        XCTAssertEqual(lockedAt[74], false, "60 s into the silence it no longer is")
        XCTAssertEqual(lockedAt[77], false)
        XCTAssertEqual(lockedAt[86], true, "found again 8 s after the music returns")
        XCTAssertLessThan(worstGridError(events.filter { $0.time >= 86 }, bpm: bpm, anchor: 78.14), 0.025)
        // Beats never stop coming.
        XCTAssertEqual(Double(events.filter { $0.time >= 14 && $0.time < 78 }.count), 64 * bpm / 60, accuracy: 2)
    }

}
