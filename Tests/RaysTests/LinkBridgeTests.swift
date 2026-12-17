import XCTest
import LinkBridge

final class LinkBridgeTests: XCTestCase {
    /// Checks that the real Ableton Link SDK is compiled and linked: creates an instance
    /// (not enabled, so no network traffic), reads the timeline and destroys it.
    func testRealLinkBridgeCapturesTimeline() throws {
        let link = try XCTUnwrap(ls_link_create(123))
        defer { ls_link_destroy(link) }
        XCTAssertFalse(ls_link_is_enabled(link))
        XCTAssertEqual(ls_link_num_peers(link), 0)
        let state = ls_link_capture(link, 4)
        XCTAssertEqual(state.tempo, 123, accuracy: 0.0001)
        XCTAssertTrue(state.beat.isFinite)
        XCTAssertGreaterThanOrEqual(state.phase, 0)
        XCTAssertLessThan(state.phase, 4)
        XCTAssertGreaterThan(state.hostTimeMicros, 0)

        ls_link_set_tempo(link, 97.5)
        XCTAssertEqual(ls_link_capture(link, 4).tempo, 97.5, accuracy: 0.0001)
        ls_link_set_tempo(link, 5000)
        // This is the real Link session, not a fake clock, so the test polls instead of assuming the
        // value is visible at once. The deadline is only an upper bound for a hung session: the loop
        // exits as soon as the clamped tempo shows up (normally on the first read). It is generous
        // because `swift test --parallel --enable-code-coverage` on a shared CI runner can stall a
        // thread for seconds. It uses the monotonic uptime clock, which wall-clock changes can't move.
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        while abs(ls_link_capture(link, 4).tempo - 999) > 0.0001 && ProcessInfo.processInfo.systemUptime < deadline {
            Thread.sleep(forTimeInterval: 0.002)
        }
        XCTAssertEqual(ls_link_capture(link, 4).tempo, 999, accuracy: 0.0001, "tempo clamped to Link range")
    }

    /// External-clock bridging aligns phase; the session is isolated from live peers.
    func testFollowBeatAlignsTempoAndPhase() throws {
        let link = try XCTUnwrap(ls_link_create(120))
        defer { ls_link_destroy(link) }
        let before = ProcessInfo.processInfo.systemUptime
        ls_link_follow_beat(link, 128, 2)
        let state = ls_link_capture(link, 4)
        // The phase keeps moving between the two calls: allow for the time actually elapsed
        // (monotonic clock), so a busy test runner can't turn scheduling delay into a failure.
        let elapsedBeats = (ProcessInfo.processInfo.systemUptime - before) * 128 / 60
        XCTAssertEqual(state.tempo, 128, accuracy: 0.0001)
        XCTAssertEqual(state.phase, 2, accuracy: 0.05 + elapsedBeats)
        ls_link_follow_beat(link, 128, 7)  // invalid beat-in-bar is ignored
        XCTAssertEqual(ls_link_capture(link, 4).tempo, 128, accuracy: 0.0001)
    }

    /// A beat heard a moment ago (or due in a moment) is pinned to its own time, not to "now".
    /// Not enabled, so the session is isolated from live peers.
    func testFollowBeatAtPinsTheBeatToItsHostTime() throws {
        let link = try XCTUnwrap(ls_link_create(120))
        defer { ls_link_destroy(link) }
        let start = ls_link_capture(link, 4).hostTimeMicros

        /// Bar position Link must show in `state` when beat `beatInBar` (0...3) fell on `micros`.
        func expected(_ state: LSLinkState, beatInBar: Double, at micros: Int64, bpm: Double) -> Double {
            let beats = beatInBar + Double(state.hostTimeMicros - micros) / 1_000_000 * bpm / 60
            let phase = beats.truncatingRemainder(dividingBy: 4)
            return phase < 0 ? phase + 4 : phase
        }
        /// Distance between two bar positions, around the bar.
        func distance(_ a: Double, _ b: Double) -> Double {
            let d = abs(a - b).truncatingRemainder(dividingBy: 4)
            return min(d, 4 - d)
        }

        // 300 ms in the past: by now the bar has moved on by 0.3 s of beats.
        let past = start - 300_000
        ls_link_follow_beat_at(link, 150, 2, past)
        var state = ls_link_capture(link, 4)
        XCTAssertEqual(state.tempo, 150, accuracy: 0.0001)
        XCTAssertLessThan(distance(state.phase, expected(state, beatInBar: 2, at: past, bpm: 150)), 0.001)

        // 200 ms in the future: the bar is still half a beat short of it.
        let future = ls_link_capture(link, 4).hostTimeMicros + 200_000
        ls_link_follow_beat_at(link, 150, 1, future)
        state = ls_link_capture(link, 4)
        XCTAssertLessThan(distance(state.phase, expected(state, beatInBar: 1, at: future, bpm: 150)), 0.001)

        // Following again with the same beat changes nothing: the nearest matching beat is kept.
        let beatBefore = state.beat, timeBefore = state.hostTimeMicros
        ls_link_follow_beat_at(link, 150, 1, future)
        state = ls_link_capture(link, 4)
        let elapsedBeats = Double(state.hostTimeMicros - timeBefore) / 1_000_000 * 150 / 60
        XCTAssertEqual(state.beat, beatBefore + elapsedBeats, accuracy: 0.001)

        // Invalid input is ignored.
        ls_link_follow_beat_at(link, 128, 7, future)
        ls_link_follow_beat_at(link, .nan, 1, future)
        ls_link_follow_beat_at(link, 128, 1, -5)
        XCTAssertEqual(ls_link_capture(link, 4).tempo, 150, accuracy: 0.0001)
    }

    /// Link's clock on macOS is the mach host clock in microseconds: the clock of `systemUptime`,
    /// which the audio tap and the beat analyser use in seconds.
    func testLinkClockIsTheHostClockInMicroseconds() throws {
        let link = try XCTUnwrap(ls_link_create(120))
        defer { ls_link_destroy(link) }
        let before = ProcessInfo.processInfo.systemUptime
        let micros = ls_link_capture(link, 4).hostTimeMicros
        let after = ProcessInfo.processInfo.systemUptime
        XCTAssertGreaterThanOrEqual(Double(micros) / 1_000_000, before - 0.001)
        XCTAssertLessThanOrEqual(Double(micros) / 1_000_000, after + 0.001)
    }

    func testInvalidExternalTempoCannotPoisonTimeline() throws {
        let link = try XCTUnwrap(ls_link_create(.nan))
        defer { ls_link_destroy(link) }
        XCTAssertEqual(ls_link_capture(link, 4).tempo, 120, accuracy: 0.001)
        ls_link_set_tempo(link, .nan)
        ls_link_follow_beat(link, .infinity, 1)
        XCTAssertEqual(ls_link_capture(link, 4).tempo, 120, accuracy: 0.001)
        XCTAssertTrue(ls_link_capture(link, 4).phase.isFinite)
    }
}
