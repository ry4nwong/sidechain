import Foundation
import SidechainTempo

/// The Track card's drawing, worked out without a view: the columns of the waveform with the part
/// of the track each lies in, how far the track has played, and the words for what comes next.
public enum TrackPicture {
    /// One column of the card.
    public struct Column: Equatable, Sendable {
        /// 0...1 of the card's half height.
        public var level: Double
        public var part: TrackPart

        public init(level: Double, part: TrackPart) {
            self.level = level
            self.part = part
        }
    }

    /// The level of every column of a track that has bars but no waveform (`strip`).
    public static let stripLevel = 0.5

    /// `count` columns across the whole track. A column's level is the loudest of the waveform
    /// columns it covers, of the loudest band there, as a share of the track's loudest column
    /// (0 for a silent track). Its part is the part of the bar at the column's middle; before the
    /// first bar and after the last one: breakdown. Empty for `count <= 0` or no waveform.
    ///
    /// With more columns than the waveform has, a waveform column is drawn more than once. The low
    /// band says how long the track is; a band that is shorter counts as silent from its end.
    public static func columns(waveform: RekordboxWaveform?, bars: [RekordboxBar], count: Int) -> [Column] {
        guard let waveform, count > 0, !waveform.low.isEmpty else { return [] }
        let length = waveform.low.count
        // The loudest band of every waveform column, and the loudest of those.
        var peaks = waveform.low
        var top: UInt8 = 0
        for index in 0..<length {
            if index < waveform.mid.count { peaks[index] = max(peaks[index], waveform.mid[index]) }
            if index < waveform.high.count { peaks[index] = max(peaks[index], waveform.high[index]) }
            top = max(top, peaks[index])
        }
        let parts = parts(bars: bars, durationMs: waveform.durationMs, count: count)
        var columns: [Column] = []
        columns.reserveCapacity(count)
        for index in 0..<count {
            let lower = index * length / count
            let upper = max(lower + 1, (index + 1) * length / count)
            var loudest: UInt8 = 0
            for column in lower..<upper { loudest = max(loudest, peaks[column]) }
            columns.append(Column(level: top == 0 ? 0 : Double(loudest) / Double(top), part: parts[index]))
        }
        return columns
    }

    /// `count` columns for a track without a waveform: from the start of the track to the end of
    /// its last bar, every column at `stripLevel` with the part of the bar at its middle. Empty for
    /// `count <= 0`, without bars, and when the last bar's end is not a time.
    public static func strip(bars: [RekordboxBar], count: Int) -> [Column] {
        let duration = durationMs(waveform: nil, bars: bars)
        guard count > 0, duration > 0 else { return [] }
        return parts(bars: bars, durationMs: duration, count: count).map { Column(level: stripLevel, part: $0) }
    }

    /// How far the track has played, 0...1; nil without a duration or for a position that is not
    /// a number.
    public static func progress(positionMs: Double?, durationMs: Double) -> Double? {
        guard let positionMs, positionMs.isFinite, durationMs.isFinite, durationMs > 0 else { return nil }
        return min(max(positionMs / durationMs, 0), 1)
    }

    /// The track's length for the card: the waveform's, or the last bar's end without one. 0 when
    /// neither says.
    public static func durationMs(waveform: RekordboxWaveform?, bars: [RekordboxBar]) -> Double {
        if let length = waveform?.durationMs, length > 0 { return length }
        guard let end = bars.last?.endMs, end.isFinite, end > 0 else { return 0 }
        return end
    }

    /// Seconds between two drawings of the playhead on a card `width` points wide: the time it
    /// takes to move half a point, so a drawing in between would look the same. Never under a
    /// thirtieth of a second (how often rekordbox is read) and never over a quarter, so a jump in
    /// the track shows at once. A quarter of a second when the length or the width is not known.
    public static func playheadInterval(durationMs: Double, width: Double) -> Double {
        let slowest = 0.25
        guard durationMs.isFinite, durationMs > 0, width.isFinite, width > 0 else { return slowest }
        return min(max(durationMs / 1000 / width / 2, 1.0 / 30), slowest)
    }

    /// "Drop in 8 bars", "Build in 1 bar"; nil when the part stays to the end or is not known.
    public static func next(_ info: RekordboxStatus.Info) -> String? {
        guard let bars = info.barsToNextPart, let next = info.nextPart, bars > 0 else { return nil }
        let name = RekordboxWording.label(next)
        return bars == 1 ? String(localized: "\(name) in 1 bar") : String(localized: "\(name) in \(String(bars)) bars")
    }

    /// The one line the card shows in place of a track; nil while a track is followed. With another
    /// beat source (the card is then seen in Layout mode only) it says what the card is for; else it
    /// is `RekordboxWording.detail`: rekordbox is not running, no track, no analysis and so on.
    public static func message(_ status: RekordboxStatus) -> String? {
        switch status {
        case .following: return nil
        case .off:
            return String(localized: "Shows the track rekordbox plays. Choose rekordbox as the beat source in Setup › Controller.")
        case .notRunning, .unknownVersion, .notReadable, .noTrack, .noAnalysis: return RekordboxWording.detail(status)
        }
    }

    /// The part at the middle of each of `count` columns that together span `durationMs` from the
    /// start of the track: the part of the bar that holds the time, breakdown where no bar does.
    private static func parts(bars: [RekordboxBar], durationMs: Double, count: Int) -> [TrackPart] {
        var parts = [TrackPart](repeating: .breakdown, count: count)
        guard !bars.isEmpty, durationMs.isFinite, durationMs >= 0 else { return parts }
        // The columns go forward in time, and so do the bars: one walk through both.
        var bar = 0
        for index in 0..<count {
            let middle = (Double(index) + 0.5) / Double(count) * durationMs
            while bar + 1 < bars.count, bars[bar + 1].startMs <= middle { bar += 1 }
            if bars[bar].startMs <= middle, middle < bars[bar].endMs { parts[index] = bars[bar].part }
        }
        return parts
    }
}
