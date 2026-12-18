import Foundation

/// Decides what to tell the Link timeline about each beat the audio analyser reports ("Listen").
///
/// Pure: it never touches Link or a clock. The caller hands it the beat, whether the analyser is
/// locked, the user's offset, and a way to read Link at a given time, and applies the answer.
/// A value, not thread-safe: the app keeps it with the analyser, behind the same lock.
///
/// Rules:
/// - Without a lock nothing is sent. Link then runs on at the last tempo it was given, which is
///   what the lights should do in a breakdown.
/// - With a lock, every beat either agrees with Link (`.inStep`: the caller only notes that the
///   external beat is alive) or is sent (`.follow`). The timeline is re-pinned only when Link's
///   tempo is more than `tempoTolerance` away or its beat falls more than `phaseTolerance` from
///   the beat heard. A steady track therefore leaves the timeline alone, and Link peers are not
///   pushed around by measurement noise.
/// - Bar position: the analyser counts beats but cannot hear where a bar starts, and its count
///   starts at 0 when it is rebuilt (a new audio output, a new sample rate). So the first locked
///   beat after `init` or `reset()` takes the bar position Link already has, and from there the
///   position counts with `beatIndex` (`beatIndex % 4 + 1` plus that constant). The bar the user
///   set with R survives a restart of the listener; the user presses R again only when the music
///   itself moved.
public struct AudioBeatFollower: Sendable {
    /// Link's tempo may differ from the analyser's by this many BPM before it is corrected. At
    /// 140 BPM a difference of 0.05 moves the beat by 0.15 ms per beat: half a minute to reach
    /// `phaseTolerance`, which then corrects it.
    public static let tempoTolerance = 0.05
    /// Link's beat may fall this many seconds from the beat heard before it is corrected. A third
    /// of a 30 Hz lighting frame, and within the analyser's own beat-to-beat jitter.
    public static let phaseTolerance = 0.010
    /// The user's "Lights earlier / later" offset in milliseconds.
    public static let offsetRange: ClosedRange<Double> = -150...150
    /// Tempos a beat may carry (the range the other external beat sources use).
    public static let bpmRange: ClosedRange<Double> = 20...400
    /// A beat further than this from "now" (seconds, either way) is never sent to Link.
    public static let maxDistanceFromNow = 2.0

    /// Link's tempo, and the beat position its timeline has at the time that was asked for.
    public struct LinkReading: Equatable, Sendable {
        public var bpm: Double
        public var beat: Double

        public init(bpm: Double, beat: Double) {
            self.bpm = bpm
            self.beat = beat
        }
    }

    /// One beat for Link: at `time`, beat `beatInBar` of a bar falls, and the tempo is `bpm`.
    public struct Follow: Equatable, Sendable {
        public var bpm: Double
        /// 1...4.
        public var beatInBar: Int
        /// Seconds on the clock of the audio buffers (in the app: the Mac's host clock).
        public var time: TimeInterval

        public init(bpm: Double, beatInBar: Int, time: TimeInterval) {
            self.bpm = bpm
            self.beatInBar = beatInBar
            self.time = time
        }

        /// `time` in microseconds for Link, or nil when this beat must not reach the timeline: a
        /// value that is not a number, a tempo outside `bpmRange`, a bar position outside 1...4, or
        /// a time before the clock started or more than `maxDistanceFromNow` from `now`.
        ///
        /// Link's clock on macOS counts microseconds of the mach host clock, and `time` counts
        /// seconds of the same clock, so the conversion is a multiplication by one million.
        public func linkMicros(now: TimeInterval) -> Int64? {
            guard bpm.isFinite, AudioBeatFollower.bpmRange.contains(bpm), (1...4).contains(beatInBar) else { return nil }
            guard time.isFinite, now.isFinite, time >= 0, abs(time - now) <= AudioBeatFollower.maxDistanceFromNow else { return nil }
            return Int64((time * 1_000_000).rounded())
        }
    }

    public enum Decision: Equatable, Sendable {
        /// Not locked, or a beat that makes no sense: do nothing.
        case ignore
        /// Link already has this beat: nothing to send, but the external beat is alive.
        case inStep
        /// Pin this beat on the Link timeline.
        case follow(Follow)
    }

    /// Added to `beatIndex` to get the bar position; nil until the first locked beat.
    private var barShift: Int?

    public init() {}

    /// Forget the bar position: call when the analyser is rebuilt and its beat count restarts.
    public mutating func reset() { barShift = nil }

    /// - Parameters:
    ///   - event: a beat from `AudioBeatAnalyzer.process`.
    ///   - locked: the analyser's `status.locked` after that call.
    ///   - offsetMs: the user's offset; positive puts the lights later. Limited to `offsetRange`.
    ///   - link: reads Link at a time on the event's clock; nil when there is no timeline to read.
    ///     Called at most once, with the time the beat is pinned to (the event's time plus the offset).
    public mutating func decide(
        _ event: AudioBeatEvent, locked: Bool, offsetMs: Double, link: (TimeInterval) -> LinkReading?
    ) -> Decision {
        guard locked, event.bpm.isFinite, Self.bpmRange.contains(event.bpm), event.time.isFinite else { return .ignore }
        let limited = min(max(offsetMs, Self.offsetRange.lowerBound), Self.offsetRange.upperBound)
        let offset = offsetMs.isFinite ? limited / 1000 : 0
        let time = event.time + offset
        var reading = link(time)
        if let found = reading, !found.bpm.isFinite || !found.beat.isFinite { reading = nil }

        let shift: Int
        if let barShift {
            shift = barShift
        } else {
            // The whole beat Link is nearest to, as a place in its bar (0...3).
            let linkPlace = reading.map { Int(pmod($0.beat.rounded(), 4)) } ?? 0
            shift = Self.place(linkPlace - Self.place(event.beatIndex))
            barShift = shift
        }
        let place = Self.place(Self.place(event.beatIndex) + shift)
        let follow = Follow(bpm: event.bpm, beatInBar: place + 1, time: time)
        guard let reading else { return .follow(follow) }

        // Beats from the nearest beat with this place in the bar to where Link is: −2..<2.
        var error = reading.beat - Double(place)
        error -= 4 * (error / 4).rounded()
        let seconds = abs(error) * 60 / event.bpm
        let tempoAgrees = abs(reading.bpm - event.bpm) <= Self.tempoTolerance
        return tempoAgrees && seconds <= Self.phaseTolerance ? .inStep : .follow(follow)
    }

    /// `value` modulo 4 as a place in the bar, 0...3, also for negative values.
    private static func place(_ value: Int) -> Int {
        let remainder = value % 4
        return remainder < 0 ? remainder + 4 : remainder
    }
}
