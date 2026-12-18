import XCTest

@testable import RaysTempo

/// The listener looks at its audio every 10 ms and reports to the screen and to Auto thirty times
/// a second: `ReportPacer` picks the ticks.
final class ReportPacerTests: XCTestCase {
    /// Reports over `seconds` of ticks `tick` apart, from the first tick on.
    private func reports(interval: TimeInterval, tick: TimeInterval, seconds: TimeInterval, start: TimeInterval = 1000) -> [TimeInterval] {
        var pacer = ReportPacer(interval: interval)
        var times: [TimeInterval] = []
        for step in 0..<Int((seconds / tick).rounded()) {
            let now = start + Double(step) * tick
            if pacer.due(at: now) { times.append(now) }
        }
        return times
    }

    func testTheFirstTickReports() {
        var pacer = ReportPacer(interval: 1.0 / 30)
        XCTAssertTrue(pacer.due(at: 5))
        XCTAssertFalse(pacer.due(at: 5.01))
    }

    /// The case of the listener: a tick every 10 ms, thirty reports a second wanted. Waiting for the
    /// interval to pass since the last report would give twenty-five.
    func testThirtyReportsASecondOnATenMillisecondTick() {
        let times = reports(interval: 1.0 / 30, tick: 0.01, seconds: 10)
        XCTAssertEqual(times.count, 300, "thirty a second over ten seconds")
        let gaps = zip(times, times.dropFirst()).map { $1 - $0 }
        XCTAssertEqual(gaps.min()!, 0.03, accuracy: 1e-6)
        XCTAssertEqual(gaps.max()!, 0.04, accuracy: 1e-6, "never more than one tick late")
    }

    func testARateTheTickDividesIsKeptExactly() {
        let times = reports(interval: 0.1, tick: 0.01, seconds: 5)
        XCTAssertEqual(times.count, 50)
        for (a, b) in zip(times, times.dropFirst()) { XCTAssertEqual(b - a, 0.1, accuracy: 1e-6) }
    }

    func testATickSlowerThanTheIntervalReportsOnEveryTick() {
        XCTAssertEqual(reports(interval: 1.0 / 30, tick: 0.05, seconds: 2).count, 40)
    }

    /// After a pause the reports start again from now: the ones missed are not sent in a burst.
    func testAPauseIsNotCaughtUp() {
        var pacer = ReportPacer(interval: 0.1)
        XCTAssertTrue(pacer.due(at: 0))
        XCTAssertTrue(pacer.due(at: 0.1))
        XCTAssertTrue(pacer.due(at: 7), "the first tick after the pause")
        XCTAssertFalse(pacer.due(at: 7.01))
        XCTAssertFalse(pacer.due(at: 7.09))
        XCTAssertTrue(pacer.due(at: 7.1))
    }

    func testAClockThatJumpsBackDoesNotStopTheReports() {
        var pacer = ReportPacer(interval: 0.1)
        XCTAssertTrue(pacer.due(at: 100))
        XCTAssertFalse(pacer.due(at: 50), "not due yet on the old schedule")
        XCTAssertTrue(pacer.due(at: 100.1))
    }

    func testAnIntervalOfZeroReportsOnEveryTick() {
        var pacer = ReportPacer(interval: -3)
        XCTAssertEqual(pacer.interval, 0)
        for now in [1.0, 1.01, 1.02] { XCTAssertTrue(pacer.due(at: now)) }
    }
}
