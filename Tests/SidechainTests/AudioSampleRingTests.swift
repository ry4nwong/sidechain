import XCTest
@testable import SidechainTempo

/// The ring sits between the audio IO thread and the analysis queue of the "Listen" beat source.
final class AudioSampleRingTests: XCTestCase {
    private func write(_ ring: AudioSampleRing, _ samples: [Float], at time: TimeInterval) {
        samples.withUnsafeBufferPointer {
            ring.write(left: $0.baseAddress!, leftStride: 1, right: nil, rightStride: 1, frames: samples.count, time: time)
        }
    }

    func testEmptyRingReadsNothing() {
        let ring = AudioSampleRing(capacity: 16, sampleRate: 100)
        XCTAssertNil(ring.read())
        XCTAssertEqual(ring.framesWritten, 0)
    }

    func testMonoBlockComesBackWithItsTime() {
        let ring = AudioSampleRing(capacity: 16, sampleRate: 100)
        write(ring, [0.1, 0.2, 0.3], at: 12.5)
        let chunk = ring.read()
        XCTAssertEqual(chunk?.samples, [0.1, 0.2, 0.3])
        XCTAssertEqual(chunk?.time, 12.5)
        XCTAssertEqual(chunk?.dropped, 0)
        XCTAssertEqual(ring.framesWritten, 3)
        XCTAssertNil(ring.read(), "a block is handed out once")
    }

    func testChosenPairIsAveragedFromAnInterleavedBuffer() {
        // Four channels per frame: master on 1–2, cue on 3–4. Only the chosen pair may be heard.
        let frames: [Float] = [
            1.0, 0.0, 0.2, 0.4,
            1.0, 0.0, -0.6, -0.2,
            1.0, 0.0, 0.5, 0.5,
        ]
        let ring = AudioSampleRing(capacity: 16, sampleRate: 100)
        frames.withUnsafeBufferPointer { p in
            let base = p.baseAddress!
            ring.write(left: base + 2, leftStride: 4, right: base + 3, rightStride: 4, frames: 3, time: 1)
        }
        let cue = ring.read()?.samples ?? []
        XCTAssertEqual(cue.count, 3)
        for (got, want) in zip(cue, [Float(0.3), -0.4, 0.5]) { XCTAssertEqual(got, want, accuracy: 1e-6) }

        frames.withUnsafeBufferPointer { p in
            let base = p.baseAddress!
            ring.write(left: base, leftStride: 4, right: base + 1, rightStride: 4, frames: 3, time: 2)
        }
        XCTAssertEqual(ring.read()?.samples, [0.5, 0.5, 0.5])
    }

    func testSeparateChannelBuffersAreAveraged() {
        let left: [Float] = [0.2, 0.4], right: [Float] = [0.6, -0.4]
        let ring = AudioSampleRing(capacity: 16, sampleRate: 100)
        left.withUnsafeBufferPointer { l in
            right.withUnsafeBufferPointer { r in
                ring.write(left: l.baseAddress!, leftStride: 1, right: r.baseAddress!, rightStride: 1, frames: 2, time: 0)
            }
        }
        let mono = ring.read()?.samples ?? []
        XCTAssertEqual(mono.count, 2)
        XCTAssertEqual(mono[0], 0.4, accuracy: 1e-6)
        XCTAssertEqual(mono[1], 0.0, accuracy: 1e-6)
    }

    func testTimeOfTheFirstSampleWhenSeveralBlocksAreWaiting() {
        let ring = AudioSampleRing(capacity: 64, sampleRate: 100)
        write(ring, [Float](repeating: 0.1, count: 10), at: 5.0)
        write(ring, [Float](repeating: 0.2, count: 10), at: 5.1)
        let chunk = ring.read()
        XCTAssertEqual(chunk?.samples.count, 20)
        XCTAssertEqual(chunk?.time ?? 0, 5.0, accuracy: 1e-9, "ten frames at 100 Hz before the newest block")
    }

    func testTheNewestBlockTimeWinsAfterAGap() {
        // The second block arrives late (a dropout): its own time stamp anchors the read.
        let ring = AudioSampleRing(capacity: 64, sampleRate: 100)
        write(ring, [Float](repeating: 0.1, count: 10), at: 5.0)
        XCTAssertEqual(ring.read()?.time ?? 0, 5.0, accuracy: 1e-9)
        write(ring, [Float](repeating: 0.2, count: 10), at: 7.0)
        XCTAssertEqual(ring.read()?.time ?? 0, 7.0, accuracy: 1e-9)
    }

    func testWrapAroundKeepsTheOrder() {
        let ring = AudioSampleRing(capacity: 8, sampleRate: 100)
        write(ring, [1, 2, 3, 4, 5, 6], at: 0)
        XCTAssertEqual(ring.read()?.samples, [1, 2, 3, 4, 5, 6])
        write(ring, [7, 8, 9, 10, 11, 12], at: 0.06)
        let chunk = ring.read()
        XCTAssertEqual(chunk?.samples, [7, 8, 9, 10, 11, 12])
        XCTAssertEqual(chunk?.dropped, 0)
    }

    func testAStalledReaderLosesTheOldestSamples() {
        let ring = AudioSampleRing(capacity: 8, sampleRate: 100)
        write(ring, [1, 2, 3, 4, 5, 6], at: 1.00)
        write(ring, [7, 8, 9, 10, 11, 12], at: 1.06)
        let chunk = ring.read()
        XCTAssertEqual(chunk?.samples, [5, 6, 7, 8, 9, 10, 11, 12])
        XCTAssertEqual(chunk?.dropped, 4)
        XCTAssertEqual(chunk?.time ?? 0, 1.04, accuracy: 1e-9, "the time of sample 5")
        write(ring, [13], at: 1.12)
        XCTAssertEqual(ring.read()?.dropped, 0, "the loss is reported once")
    }

    func testABlockLargerThanTheRingKeepsItsEnd() {
        let ring = AudioSampleRing(capacity: 4, sampleRate: 100)
        write(ring, [1, 2, 3, 4, 5, 6, 7, 8, 9, 10], at: 2.0)
        let chunk = ring.read()
        XCTAssertEqual(chunk?.samples, [7, 8, 9, 10])
        XCTAssertEqual(chunk?.dropped, 6)
        XCTAssertEqual(chunk?.time ?? 0, 2.06, accuracy: 1e-9)
        XCTAssertEqual(ring.framesWritten, 10)
    }

    func testEmptyAndInvalidWritesAreIgnored() {
        let ring = AudioSampleRing(capacity: 0, sampleRate: 0)
        XCTAssertEqual(ring.capacity, 1, "never a zero-sized buffer")
        XCTAssertEqual(ring.sampleRate, 1)
        write(ring, [], at: 0)
        let one: [Float] = [0.5]
        one.withUnsafeBufferPointer {
            ring.write(left: $0.baseAddress!, leftStride: 1, right: nil, rightStride: 1, frames: -3, time: 0)
        }
        XCTAssertNil(ring.read())
    }

    func testWriterAndReaderOnDifferentThreadsLoseNothingUnnoticed() {
        let ring = AudioSampleRing(capacity: 4096, sampleRate: 48000)
        let total = 200_000
        let block = 256
        let writer = expectation(description: "writer")
        DispatchQueue.global().async {
            var next = 0
            var buffer = [Float](repeating: 0, count: block)
            while next < total {
                let n = min(block, total - next)
                for i in 0..<n { buffer[i] = Float(next + i) }
                buffer.withUnsafeBufferPointer {
                    ring.write(left: $0.baseAddress!, leftStride: 1, right: nil, rightStride: 1, frames: n, time: Double(next) / 48000)
                }
                next += n
            }
            writer.fulfill()
        }
        var expected = 0
        var received = 0
        var dropped = 0
        let deadline = Date().addingTimeInterval(10)
        while expected < total, Date() < deadline {
            guard let chunk = ring.read() else { continue }
            expected += chunk.dropped
            dropped += chunk.dropped
            XCTAssertEqual(chunk.time, Double(expected) / 48000, accuracy: 1e-6)
            for sample in chunk.samples {
                if sample != Float(expected) { return XCTFail("expected \(expected), got \(sample)") }
                expected += 1
            }
            received += chunk.samples.count
        }
        wait(for: [writer], timeout: 10)
        XCTAssertEqual(received + dropped, total)
        XCTAssertEqual(ring.framesWritten, Int64(total))
    }
}

final class AudioChannelPairTests: XCTestCase {
    func testStereoOutputHasOnePair() {
        XCTAssertEqual(AudioChannelPair.count(streams: [2]), 1)
        XCTAssertEqual(AudioChannelPair.locate(pair: 0, streams: [2]), AudioChannelPair(pair: 0, stream: 0, left: 0, right: 1))
    }

    func testMasterAndCueInOneStreamOfFour() {
        XCTAssertEqual(AudioChannelPair.count(streams: [4]), 2)
        XCTAssertEqual(AudioChannelPair.locate(pair: 0, streams: [4]), AudioChannelPair(pair: 0, stream: 0, left: 0, right: 1))
        XCTAssertEqual(AudioChannelPair.locate(pair: 1, streams: [4]), AudioChannelPair(pair: 1, stream: 0, left: 2, right: 3))
    }

    func testMasterAndCueInTwoStreamsOfTwo() {
        XCTAssertEqual(AudioChannelPair.count(streams: [2, 2]), 2)
        XCTAssertEqual(AudioChannelPair.locate(pair: 0, streams: [2, 2]), AudioChannelPair(pair: 0, stream: 0, left: 0, right: 1))
        XCTAssertEqual(AudioChannelPair.locate(pair: 1, streams: [2, 2]), AudioChannelPair(pair: 1, stream: 1, left: 0, right: 1))
    }

    func testAMissingPairFallsBackToTheFirst() {
        // Preferences saved for a four-channel controller, now a plain stereo output.
        XCTAssertEqual(AudioChannelPair.locate(pair: 1, streams: [2]), AudioChannelPair(pair: 0, stream: 0, left: 0, right: 1))
        XCTAssertEqual(AudioChannelPair.locate(pair: -1, streams: [4]), AudioChannelPair(pair: 0, stream: 0, left: 0, right: 1))
        XCTAssertEqual(AudioChannelPair.locate(pair: 9, streams: [2, 2])?.pair, 0)
    }

    func testOddAndSingleChannelStreamsAreHeardAlone() {
        XCTAssertEqual(AudioChannelPair.locate(pair: 0, streams: [1]), AudioChannelPair(pair: 0, stream: 0, left: 0, right: nil))
        XCTAssertEqual(AudioChannelPair.count(streams: [3]), 2)
        XCTAssertEqual(AudioChannelPair.locate(pair: 1, streams: [3]), AudioChannelPair(pair: 1, stream: 0, left: 2, right: nil))
        // One stream per channel: the pair's second channel is in another stream.
        XCTAssertEqual(AudioChannelPair.locate(pair: 1, streams: [1, 1, 1, 1]), AudioChannelPair(pair: 1, stream: 2, left: 0, right: nil))
    }

    func testEmptyStreamsAreSkippedAndNoChannelsMeansNoPair() {
        XCTAssertNil(AudioChannelPair.locate(pair: 0, streams: []))
        XCTAssertNil(AudioChannelPair.locate(pair: 0, streams: [0, 0]))
        XCTAssertEqual(AudioChannelPair.count(streams: []), 0)
        XCTAssertEqual(AudioChannelPair.locate(pair: 1, streams: [0, 2, 0, 2]), AudioChannelPair(pair: 1, stream: 3, left: 0, right: 1))
        XCTAssertEqual(AudioChannelPair.count(streams: [2, -4, 2]), 2)
    }
}
