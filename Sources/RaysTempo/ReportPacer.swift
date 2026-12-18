import Foundation

/// Decides, on a clock that ticks at its own pace, which ticks carry a report, so that reports
/// go out at a wanted rate on average.
///
/// A check of "has the interval passed since the last report" rounds every wait up to a whole
/// number of ticks: with a tick every 10 ms and thirty reports a second wanted, it reports every
/// 40 ms, which is twenty-five a second. Here each report is due one interval after the moment the
/// last one was due, not after the tick that carried it, so the rounding does not add up.
public struct ReportPacer: Sendable {
    /// Seconds between two reports.
    public let interval: TimeInterval
    /// How far before its moment a report may go out: half a millisecond.
    static let slack: TimeInterval = 0.0005
    /// The moment the next report is due; nil before the first tick, which always reports.
    private var next: TimeInterval?

    public init(interval: TimeInterval) {
        self.interval = max(0, interval)
    }

    /// - Parameter now: the time of this tick, in seconds on any steady clock.
    /// - Returns: true when this tick carries a report.
    public mutating func due(at now: TimeInterval) -> Bool {
        guard let due = next else {
            next = now + interval
            return true
        }
        // A tick that lands a hair before the moment counts: the ticks of a timer are never exact,
        // and a tick missed by a rounding error would make the report a whole tick late.
        guard now >= due - Self.slack else { return false }
        // After a pause longer than an interval (the Mac slept, the queue was held up) the reports
        // start again from now: they are not caught up one after the other.
        let following = due + interval
        next = following > now ? following : now + interval
        return true
    }
}

/// The largest sample of the last few ticks: the peak a level meter shows.
///
/// The meter's span is counted in ticks, not in reports, so reporting more often does not shorten
/// it: with a tick every 10 ms and ten slots the peak covers the last tenth of a second, whether it
/// is read ten or thirty times a second.
public struct PeakWindow: Sendable {
    private var peaks: [Float]
    private var index = 0

    /// - Parameter ticks: how many ticks the peak covers; at least one.
    public init(ticks: Int) {
        peaks = [Float](repeating: 0, count: max(1, ticks))
    }

    /// The largest magnitude written in the last `ticks` ticks; 0 when all of them were silent.
    public var peak: Float { peaks.max() ?? 0 }

    /// One tick: the largest magnitude of the samples that arrived in it, or 0 when none did. A
    /// value that is not a number counts as 0.
    public mutating func write(_ peak: Float) {
        peaks[index] = peak.isFinite ? abs(peak) : 0
        index = (index + 1) % peaks.count
    }
}
