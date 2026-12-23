import XCTest

@testable import SidechainTempo

/// The true-level readings of the analyser: `loudness`, `bass` and `silent`.
final class SoundMeterTests: XCTestCase {
    private let sampleRate = 44_100.0

    // Synthetic audio.

    /// The amplitude of a sine whose RMS is `decibels` dBFS.
    private func amplitude(rms decibels: Double) -> Double {
        2.0.squareRoot() * pow(10, decibels / 20)
    }

    /// The RMS in dBFS of a sine of amplitude `amplitude`.
    private func level(ofSine amplitude: Double) -> Double {
        20 * log10(amplitude / 2.0.squareRoot())
    }

    private func sine(_ frequency: Double, amplitude: Double, seconds: Double, sampleRate: Double? = nil) -> [Float] {
        let rate = sampleRate ?? self.sampleRate
        let count = Int((seconds * rate).rounded())
        return (0..<count).map { Float(amplitude * sin(2 * Double.pi * frequency * Double($0) / rate)) }
    }

    private func zeros(seconds: Double, sampleRate: Double? = nil) -> [Float] {
        [Float](repeating: 0, count: Int((seconds * (sampleRate ?? self.sampleRate)).rounded()))
    }

    /// Feeds `samples` in buffers of `chunk` samples.
    private func feed(_ analyzer: inout AudioBeatAnalyzer, _ samples: [Float], chunk: Int = 441) {
        var index = 0
        while index < samples.count {
            let end = min(index + chunk, samples.count)
            _ = analyzer.process(Array(samples[index..<end]), at: .nan)
            index = end
        }
    }

    /// Feeds `samples` in small buffers and returns the seconds from their start to the first
    /// buffer after which `silent` reads `value`; nil when it never does.
    private func secondsUntilSilent(_ value: Bool, _ analyzer: inout AudioBeatAnalyzer, _ samples: [Float]) -> Double? {
        let chunk = 32
        var index = 0
        var found: Double?
        while index < samples.count {
            let end = min(index + chunk, samples.count)
            _ = analyzer.process(Array(samples[index..<end]), at: .nan)
            index = end
            if found == nil, analyzer.status.silent == value { found = Double(end) / sampleRate }
        }
        return found
    }

    // The detector's part.

    func testAHopCarriesThePlainMeanSquareOfItsSamples() throws {
        var detector = OnsetDetector(sampleRate: sampleRate, hop: 441)
        let samples = [Float](repeating: 0.5, count: 441)
        let step = detector.consume(samples, from: 0, count: samples.count)
        XCTAssertEqual(try XCTUnwrap(step.frame).power, 0.25, accuracy: 1e-12)
        // The next hop starts from nothing: alternating full scale is a mean square of 1.
        let square = (0..<441).map { Float($0 % 2 == 0 ? 1 : -1) }
        let next = detector.consume(square, from: 0, count: square.count)
        XCTAssertEqual(try XCTUnwrap(next.frame).power, 1, accuracy: 1e-12)
    }

    func testAFrameWithoutPowerStillBuilds() {
        XCTAssertEqual(OnsetFrame(low: 0, high: 0, peak: 0, lowPower: 0).power, 0)
    }

    // The meter on its own.

    private func frame(_ power: Double, low: Double? = nil) -> OnsetFrame {
        OnsetFrame(low: 0, high: 0, peak: power.squareRoot(), lowPower: low ?? power, power: power)
    }

    func testBeforeAnySoundTheMeterIsSilentAndReadsNoSound() {
        let meter = SoundMeter(frameRate: 100)
        XCTAssertTrue(meter.silent)
        XCTAssertEqual(meter.loudness, AudioAnalysisStatus.noSound)
        XCTAssertEqual(meter.bass, AudioAnalysisStatus.noSound)
    }

    func testAWindowThatIsNotFullAveragesWhatItHolds() {
        var meter = SoundMeter(frameRate: 100)
        meter.add(frame(0.01, low: 0.001))
        XCTAssertEqual(meter.loudness, -20, accuracy: 1e-9)
        XCTAssertEqual(meter.bass, -30, accuracy: 1e-9)
        XCTAssertFalse(meter.silent, "the first hop of sound ends the silence")
        meter.add(frame(0.03, low: 0.003))
        XCTAssertEqual(meter.loudness, 10 * log10(0.02), accuracy: 1e-9)
        XCTAssertEqual(meter.bass, 10 * log10(0.002), accuracy: 1e-9)
    }

    /// Slow down: when the music gets quieter the long average holds the reading, which takes the
    /// whole second to come down.
    func testAQuieterPartComesDownOverOneSecond() {
        var meter = SoundMeter(frameRate: 100)
        for _ in 0..<300 { meter.add(frame(0.1)) }
        XCTAssertEqual(meter.loudness, -10, accuracy: 1e-9)
        XCTAssertEqual(meter.bass, -10, accuracy: 1e-9)
        for _ in 0..<50 { meter.add(frame(0.001)) }
        XCTAssertEqual(meter.loudness, 10 * log10((0.1 + 0.001) / 2), accuracy: 1e-9, "half a second later the loudness is half way")
        XCTAssertEqual(meter.bass, meter.loudness, accuracy: 1e-9, "all of the sound is bass, before and after")
        for _ in 0..<49 { meter.add(frame(0.001)) }
        XCTAssertGreaterThan(meter.loudness, -30 + 0.1, "one hop of the old level is still in the long average")
        meter.add(frame(0.001))
        XCTAssertEqual(meter.loudness, -30, accuracy: 1e-9)
        XCTAssertEqual(meter.bass, -30, accuracy: 1e-9)
    }

    /// Fast up: when the music gets louder the short average shows it. The new level is read in
    /// full after four tenths of a second; the long average alone would need the whole second.
    func testALouderPartIsReadWithinFourTenthsOfASecond() {
        var meter = SoundMeter(frameRate: 100)
        for _ in 0..<300 { meter.add(frame(0.01)) }
        XCTAssertEqual(meter.loudness, -20, accuracy: 1e-9)
        for _ in 0..<10 { meter.add(frame(0.25)) }
        // A tenth of a second in: the short average holds 10 loud hops in 40, the long one 10 in 100.
        XCTAssertEqual(meter.loudness, 10 * log10((10 * 0.25 + 30 * 0.01) / 40), accuracy: 1e-9)
        XCTAssertGreaterThan(meter.loudness, 10 * log10((10 * 0.25 + 90 * 0.01) / 100) + 3, "well above the long average alone")
        for _ in 0..<30 { meter.add(frame(0.25)) }
        XCTAssertEqual(meter.loudness, 10 * log10(0.25), accuracy: 1e-9, "the new level, after 0.4 s")
        XCTAssertLessThan(10 * log10((40 * 0.25 + 60 * 0.01) / 100), 10 * log10(0.25) - 3.5, "the long average is still 3.5 dB short")
        for _ in 0..<200 { meter.add(frame(0.25)) }
        XCTAssertEqual(meter.loudness, 10 * log10(0.25), accuracy: 1e-9, "and it stays there")
    }

    /// Hits with gaps between them: the short average rises and falls with every hit, and the long
    /// one keeps the reading from following it down.
    func testTheReadingDoesNotDipBetweenTwoHits() {
        var meter = SoundMeter(frameRate: 100)
        var powers: [Double] = []
        var lowest = Double.infinity
        for hop in 0..<600 {
            // A tenth of a second loud, four tenths soft: a kick every half second.
            let power = hop % 50 < 10 ? 0.3 : 0.003
            meter.add(frame(power))
            powers.append(power)
            guard hop >= 100 else { continue }
            let long = 10 * log10(powers.suffix(100).reduce(0, +) / 100)
            XCTAssertGreaterThanOrEqual(meter.loudness, long - 1e-9, "never under the average of the last second")
            lowest = min(lowest, meter.loudness)
        }
        // The average of a full second of this pattern: the reading never falls under it.
        XCTAssertEqual(lowest, 10 * log10((20 * 0.3 + 80 * 0.003) / 100), accuracy: 1e-9)
    }

    /// The bass is read as its share of the sound on both spans, and the larger share counts.
    func testTheBassOfADropIsThereAtOnceAndASnareDoesNotTakeItAway() {
        var meter = SoundMeter(frameRate: 100)
        // A build: sound without bass.
        for _ in 0..<300 { meter.add(frame(0.001, low: 0)) }
        XCTAssertEqual(meter.bass, AudioAnalysisStatus.noSound)
        // The drop: half of the sound is bass. Two tenths of a second in, both spans already show
        // it well within 8 dB of the loudness (`SoundReading.bassEnters`). The long span reads the
        // bass on its last half second against the loudness of the whole second, so there it has
        // the larger share.
        for _ in 0..<20 { meter.add(frame(0.1, low: 0.05)) }
        XCTAssertEqual(meter.loudness, 10 * log10((20 * 0.1 + 20 * 0.001) / 40), accuracy: 1e-9)
        let early = (20 * 0.05) / (20 * 0.1 + 20 * 0.001)
        let earlyLong = ((20 * 0.05) / 50) / ((20 * 0.1 + 80 * 0.001) / 100)
        XCTAssertEqual(meter.loudness - meter.bass, -10 * log10(max(early, earlyLong)), accuracy: 1e-9)
        XCTAssertLessThan(-10 * log10(early), 3.1, "the short span alone has it too")
        // The drop goes on, then a loud hit without bass (a snare): the long span keeps the bass.
        for _ in 0..<200 { meter.add(frame(0.1, low: 0.05)) }
        XCTAssertEqual(meter.loudness - meter.bass, 10 * log10(2), accuracy: 1e-9)
        for _ in 0..<10 { meter.add(frame(0.3, low: 0)) }
        let short = (30 * 0.05) / (30 * 0.1 + 10 * 0.3)
        let long = ((40 * 0.05) / 50) / ((90 * 0.1 + 10 * 0.3) / 100)
        XCTAssertGreaterThan(long, short)
        XCTAssertEqual(meter.loudness - meter.bass, -10 * log10(long), accuracy: 1e-9)
        XCTAssertLessThan(meter.loudness - meter.bass, 8, "still within the limit of a present bass")
    }

    /// The long span reads the bass on half a second and the loudness on a whole one, so right after
    /// a drop made of bass lands its bass alone would outweigh the whole second. A part is never
    /// more than the whole: the bass never reads above the loudness.
    func testTheBassNeverReadsAboveTheLoudness() {
        var meter = SoundMeter(frameRate: 100)
        // A quiet build without bass, then a drop that is all bass.
        for _ in 0..<300 { meter.add(frame(0.001, low: 0)) }
        for hop in 0..<200 {
            meter.add(frame(0.2, low: 0.2))
            XCTAssertLessThanOrEqual(meter.bass, meter.loudness + 1e-9, "hop \(hop)")
        }
        // Without the limit the long span, half a second in, would say 0.2 against a second's 0.1005.
        var early = SoundMeter(frameRate: 100)
        for _ in 0..<300 { early.add(frame(0.001, low: 0)) }
        for _ in 0..<50 { early.add(frame(0.2, low: 0.2)) }
        XCTAssertEqual(early.loudness, 10 * log10(0.2), accuracy: 1e-9)
        XCTAssertEqual(early.bass, early.loudness, accuracy: 1e-9, "all of the sound, and no more")
    }

    func testHopsUnderTheSilenceLimitAreNotWritten() {
        var meter = SoundMeter(frameRate: 100)
        for _ in 0..<100 { meter.add(frame(0.1, low: 0.05)) }
        let loudness = meter.loudness
        let bass = meter.bass
        // -45 dBFS is a mean square of 3.16e-5: just under it, and nothing at all.
        // (Six seconds in all: under the eight after which the readings are forgotten.)
        for _ in 0..<300 { meter.add(frame(3.1e-5)) }
        for _ in 0..<300 { meter.add(frame(0)) }
        XCTAssertEqual(meter.loudness, loudness)
        XCTAssertEqual(meter.bass, bass)
        XCTAssertTrue(meter.silent)
        // At the limit a hop is written.
        meter.add(frame(pow(10, -4.5)))
        XCTAssertLessThan(meter.loudness, loudness)
    }

    func testTheBassIsGatedByTheFullLevelNotByItsOwn() {
        var meter = SoundMeter(frameRate: 100)
        // Loud without any bass: the hops are written, and the bass reads the floor.
        for _ in 0..<100 { meter.add(frame(0.1, low: 0)) }
        XCTAssertEqual(meter.loudness, -10, accuracy: 1e-9)
        XCTAssertEqual(meter.bass, AudioAnalysisStatus.noSound)
        // A rumble under a silent mix is not written.
        for _ in 0..<100 { meter.add(frame(1e-6, low: 0.5)) }
        XCTAssertEqual(meter.bass, AudioAnalysisStatus.noSound)
    }

    func testSilenceTakesFiftyMillisecondsAndEndsAboveMinusForty() {
        var meter = SoundMeter(frameRate: 100)
        for _ in 0..<20 { meter.add(frame(0.1)) }
        XCTAssertFalse(meter.silent)
        for hop in 1...4 {
            meter.add(frame(0))
            XCTAssertFalse(meter.silent, "hop \(hop): the last 50 ms still hold sound")
        }
        meter.add(frame(0))
        XCTAssertTrue(meter.silent)
        // -42 dBFS: above the limit that starts silence, under the one that ends it.
        for _ in 0..<50 { meter.add(frame(pow(10, -4.2))) }
        XCTAssertTrue(meter.silent)
        for _ in 0..<5 { meter.add(frame(pow(10, -3.8))) }
        XCTAssertFalse(meter.silent)
        // And once there is sound, -42 dBFS is still sound.
        for _ in 0..<50 { meter.add(frame(pow(10, -4.2))) }
        XCTAssertFalse(meter.silent)
        for _ in 0..<5 { meter.add(frame(pow(10, -4.6))) }
        XCTAssertTrue(meter.silent)
    }

    func testAValueThatIsNotFiniteIsSilenceAndIsNeverStored() {
        var meter = SoundMeter(frameRate: 100)
        for _ in 0..<100 { meter.add(frame(0.1, low: 0.05)) }
        let loudness = meter.loudness
        let bass = meter.bass
        for _ in 0..<5 {
            meter.add(frame(.nan))
            meter.add(frame(.infinity))
            meter.add(frame(0.1, low: .nan))
            meter.add(frame(0.1, low: .infinity))
        }
        XCTAssertEqual(meter.loudness, loudness)
        XCTAssertEqual(meter.bass, bass)
        XCTAssertTrue(meter.silent, "20 broken hops are 200 ms of silence")
        meter.add(frame(0.1, low: 0.05))
        XCTAssertFalse(meter.silent)
        XCTAssertEqual(meter.loudness, loudness, accuracy: 1e-9)
    }

    func testTheRunningSumsDoNotDrift() {
        var meter = SoundMeter(frameRate: 100)
        var seed: UInt32 = 0x1234_5678
        var recent: [Double] = []
        // Not a whole number of turns of either window: the last values are on the running sums.
        for _ in 0..<50_037 {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            // Powers over four decades, all above the silence limit.
            let power = pow(10, -4 + 4 * Double(seed >> 8) / Double(1 << 24))
            meter.add(frame(power, low: power / 3))
            recent.append(power)
        }
        let long = recent.suffix(100).reduce(0, +) / 100
        let short = recent.suffix(40).reduce(0, +) / 40
        let loudest = max(long, short)
        // The bass is a third of every hop: a third of the short span, and of the long one the
        // share its last half second has in the whole second.
        let share = max(1.0 / 3, recent.suffix(50).reduce(0, +) / 50 / 3 / long)
        XCTAssertEqual(meter.loudness, 10 * log10(loudest), accuracy: 1e-9)
        XCTAssertEqual(meter.bass, 10 * log10(loudest * share), accuracy: 1e-9)
    }

    func testAHugeHopIsGoneFromTheSumsAfterOneTurnOfTheWindow() {
        // A running sum alone would lose everything it held to the rounding of 1e30.
        var meter = SoundMeter(frameRate: 100)
        for _ in 0..<100 { meter.add(frame(0.1, low: 0.01)) }
        meter.add(frame(1e30, low: 1e30))
        for _ in 0..<199 { meter.add(frame(0.1, low: 0.01)) }
        XCTAssertEqual(meter.loudness, -10, accuracy: 1e-9)
        XCTAssertEqual(meter.bass, -20, accuracy: 1e-9)
    }

    // Through the analyser.

    func testASineReadsItsTrueLevel() {
        for amplitude in [1.0, 0.5, 0.1, 0.02] {
            var analyzer = AudioBeatAnalyzer(sampleRate: sampleRate)
            feed(&analyzer, sine(1000, amplitude: amplitude, seconds: 2))
            XCTAssertEqual(analyzer.status.loudness, level(ofSine: amplitude), accuracy: 0.3, "amplitude \(amplitude)")
            XCTAssertFalse(analyzer.status.silent)
        }
    }

    func testSixtyHertzCountsFullyAsBass() {
        var analyzer = AudioBeatAnalyzer(sampleRate: sampleRate)
        feed(&analyzer, sine(60, amplitude: 0.5, seconds: 2))
        XCTAssertEqual(analyzer.status.loudness, level(ofSine: 0.5), accuracy: 0.3)
        XCTAssertEqual(analyzer.status.bass, level(ofSine: 0.5), accuracy: 0.3)
    }

    func testOneKilohertzIsNotBass() {
        var analyzer = AudioBeatAnalyzer(sampleRate: sampleRate)
        feed(&analyzer, sine(1000, amplitude: 0.5, seconds: 2))
        XCTAssertLessThanOrEqual(analyzer.status.bass, analyzer.status.loudness - 30)
        XCTAssertGreaterThanOrEqual(analyzer.status.bass, AudioAnalysisStatus.noSound)
    }

    func testBassUnderAMixReadsItsOwnLevel() {
        // 60 Hz at -12 dBFS under 1 kHz at -9 dBFS: the two powers add up in the loudness.
        let low = sine(60, amplitude: amplitude(rms: -12), seconds: 2)
        let mid = sine(1000, amplitude: amplitude(rms: -9), seconds: 2)
        var analyzer = AudioBeatAnalyzer(sampleRate: sampleRate)
        feed(&analyzer, zip(low, mid).map { $0 + $1 })
        XCTAssertEqual(analyzer.status.loudness, 10 * log10(pow(10, -1.2) + pow(10, -0.9)), accuracy: 0.3)
        XCTAssertEqual(analyzer.status.bass, -12, accuracy: 0.4)
    }

    func testSilenceWithinSeventyMillisecondsAndTheReadingsHold() throws {
        var analyzer = AudioBeatAnalyzer(sampleRate: sampleRate)
        // The sound stops in the middle of a hop.
        feed(&analyzer, sine(60, amplitude: 0.5, seconds: 2.0037))
        let playing = analyzer.status
        XCTAssertFalse(playing.silent)
        let delay = try XCTUnwrap(secondsUntilSilent(true, &analyzer, zeros(seconds: 0.2)))
        XCTAssertLessThanOrEqual(delay, 0.07)
        let stopped = analyzer.status
        XCTAssertEqual(stopped.loudness, playing.loudness, accuracy: 0.1)
        XCTAssertEqual(stopped.bass, playing.bass, accuracy: 0.1)
        feed(&analyzer, zeros(seconds: 3))
        XCTAssertTrue(analyzer.status.silent)
        XCTAssertEqual(analyzer.status.loudness, stopped.loudness, "silence does not enter the average")
        XCTAssertEqual(analyzer.status.bass, stopped.bass)
        XCTAssertEqual(analyzer.status.loudness, level(ofSine: 0.5), accuracy: 0.3)
    }

    func testAfterEightSecondsOfSilenceTheReadingsAreForgotten() {
        XCTAssertEqual(SoundMeter.forgetSeconds, 8)
        var analyzer = AudioBeatAnalyzer(sampleRate: sampleRate)
        let loud = amplitude(rms: -5)
        feed(&analyzer, sine(60, amplitude: loud, seconds: 2))
        XCTAssertEqual(analyzer.status.loudness, -5, accuracy: 0.3)
        feed(&analyzer, zeros(seconds: 7.5))
        XCTAssertEqual(analyzer.status.loudness, -5, accuracy: 0.3, "a pause under eight seconds comes back where it left")
        feed(&analyzer, zeros(seconds: 1))
        XCTAssertEqual(analyzer.status.loudness, AudioAnalysisStatus.noSound)
        XCTAssertEqual(analyzer.status.bass, AudioAnalysisStatus.noSound)
        XCTAssertTrue(analyzer.status.silent)

        // A quiet intro after it is read as what it is, at once, not as the loud ending before.
        feed(&analyzer, sine(1000, amplitude: amplitude(rms: -20), seconds: 0.1))
        XCTAssertFalse(analyzer.status.silent)
        XCTAssertEqual(analyzer.status.loudness, -20, accuracy: 0.3)
        feed(&analyzer, zeros(seconds: 30))
        XCTAssertEqual(analyzer.status.loudness, AudioAnalysisStatus.noSound, "and a long silence does not overflow anything")
    }

    func testSoundComingBackEndsSilenceWithinThirtyMilliseconds() throws {
        var analyzer = AudioBeatAnalyzer(sampleRate: sampleRate)
        feed(&analyzer, sine(1000, amplitude: 0.5, seconds: 2))
        // The silence ends in the middle of a hop.
        feed(&analyzer, zeros(seconds: 3.0041))
        XCTAssertTrue(analyzer.status.silent)
        let delay = try XCTUnwrap(secondsUntilSilent(false, &analyzer, sine(1000, amplitude: 0.5, seconds: 0.2)))
        XCTAssertLessThanOrEqual(delay, 0.03)
    }

    func testQuietSoundAfterSilenceStaysSilentUntilMinusForty() {
        for (decibels, silent) in [(-42.0, true), (-38.0, false)] {
            var analyzer = AudioBeatAnalyzer(sampleRate: sampleRate)
            feed(&analyzer, sine(1000, amplitude: 0.5, seconds: 1))
            feed(&analyzer, zeros(seconds: 1))
            XCTAssertTrue(analyzer.status.silent)
            feed(&analyzer, sine(1000, amplitude: amplitude(rms: decibels), seconds: 1))
            XCTAssertEqual(analyzer.status.silent, silent, "\(decibels) dBFS after silence")
        }
        // The same from the start: silent before any sound.
        for (decibels, silent) in [(-42.0, true), (-38.0, false)] {
            var analyzer = AudioBeatAnalyzer(sampleRate: sampleRate)
            XCTAssertTrue(analyzer.status.silent)
            feed(&analyzer, sine(1000, amplitude: amplitude(rms: decibels), seconds: 1))
            XCTAssertEqual(analyzer.status.silent, silent, "\(decibels) dBFS from the start")
        }
    }

    func testSameAnswersAtBothSampleRatesAndForEveryBufferSize() {
        var perRate: [AudioAnalysisStatus] = []
        for rate in [44_100.0, 48_000.0] {
            // Bass and mids, a cut, the music again, and a cut at the end.
            func mix(seconds: Double) -> [Float] {
                let low = sine(60, amplitude: 0.4, seconds: seconds, sampleRate: rate)
                let mid = sine(1000, amplitude: 0.2, seconds: seconds, sampleRate: rate)
                return zip(low, mid).map { $0 + $1 }
            }
            let playing = mix(seconds: 1.5) + zeros(seconds: 0.5, sampleRate: rate) + mix(seconds: 0.75)
            let stopped = playing + zeros(seconds: 0.5, sampleRate: rate)
            var readings: [[AudioAnalysisStatus]] = []
            for chunk in [64, 441, 4096] {
                var analyzer = AudioBeatAnalyzer(sampleRate: rate)
                feed(&analyzer, playing, chunk: chunk)
                let during = analyzer.status
                feed(&analyzer, Array(stopped[playing.count...]), chunk: chunk)
                readings.append([during, analyzer.status])
            }
            XCTAssertEqual(readings[1], readings[0], "\(rate) Hz: 441 against 64 samples")
            XCTAssertEqual(readings[2], readings[0], "\(rate) Hz: 4096 against 64 samples")
            XCTAssertFalse(readings[0][0].silent)
            XCTAssertTrue(readings[0][1].silent)
            XCTAssertEqual(readings[0][1].loudness, 10 * log10(0.08 + 0.02), accuracy: 0.3)
            XCTAssertEqual(readings[0][1].bass, 10 * log10(0.08), accuracy: 0.4)
            perRate.append(readings[0][1])
        }
        XCTAssertEqual(perRate[0].loudness, perRate[1].loudness, accuracy: 0.1)
        XCTAssertEqual(perRate[0].bass, perRate[1].bass, accuracy: 0.1)
        XCTAssertEqual(perRate[0].silent, perRate[1].silent)
    }

    func testBrokenSamplesDoNotPoisonLaterReadings() {
        var analyzer = AudioBeatAnalyzer(sampleRate: sampleRate)
        feed(&analyzer, sine(60, amplitude: 0.5, seconds: 1))
        var broken = sine(60, amplitude: 0.5, seconds: 0.1)
        broken[10] = .nan
        broken[900] = .infinity
        broken[2000] = -.infinity
        feed(&analyzer, broken)
        XCTAssertTrue(analyzer.status.loudness.isFinite)
        XCTAssertTrue(analyzer.status.bass.isFinite)
        feed(&analyzer, [Float](repeating: .nan, count: 4410))
        XCTAssertTrue(analyzer.status.silent, "audio that is not a number is silence")
        XCTAssertEqual(analyzer.status.loudness, level(ofSine: 0.5), accuracy: 0.3, "and it is not stored")
        feed(&analyzer, sine(60, amplitude: 0.25, seconds: 2))
        XCTAssertFalse(analyzer.status.silent)
        XCTAssertEqual(analyzer.status.loudness, level(ofSine: 0.25), accuracy: 0.3)
        XCTAssertEqual(analyzer.status.bass, level(ofSine: 0.25), accuracy: 0.3)
    }

    func testResetReturnsToNoSound() {
        var analyzer = AudioBeatAnalyzer(sampleRate: sampleRate)
        XCTAssertEqual(analyzer.status.loudness, AudioAnalysisStatus.noSound)
        XCTAssertEqual(analyzer.status.bass, AudioAnalysisStatus.noSound)
        XCTAssertTrue(analyzer.status.silent)
        feed(&analyzer, sine(60, amplitude: 0.5, seconds: 2))
        XCTAssertFalse(analyzer.status.silent)
        analyzer.reset()
        XCTAssertEqual(analyzer.status.loudness, AudioAnalysisStatus.noSound)
        XCTAssertEqual(analyzer.status.bass, AudioAnalysisStatus.noSound)
        XCTAssertTrue(analyzer.status.silent)
    }

    func testTheOldEnergyReadingIsUnchanged() {
        // The bass ratio keeps working beside the new readings.
        var analyzer = AudioBeatAnalyzer(sampleRate: sampleRate)
        feed(&analyzer, sine(60, amplitude: 0.5, seconds: 3))
        XCTAssertGreaterThan(analyzer.status.energy, 0.9)
        XCTAssertEqual(analyzer.status.level, 0.5, accuracy: 0.01)
    }
}
