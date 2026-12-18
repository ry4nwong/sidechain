import Foundation

/// A beat found in the audio.
public struct AudioBeatEvent: Equatable, Sendable {
    public var bpm: Double
    /// Time of the beat on the caller's clock (same clock as `process(_:at:)`), may be slightly in the past.
    public var time: TimeInterval
    /// Running count; `beatIndex % 4` is the tracker's guess at the position in the bar.
    public var beatIndex: Int

    public init(bpm: Double, time: TimeInterval, beatIndex: Int) {
        self.bpm = bpm
        self.time = time
        self.beatIndex = beatIndex
    }
}

/// What the analyser currently hears.
public struct AudioAnalysisStatus: Equatable, Sendable {
    /// Nil until a tempo is found. Keeps the last tempo while the music has no beat.
    public var bpm: Double?
    /// Tempo and phase are stable: recent onsets keep confirming the beat grid.
    public var locked: Bool
    /// 0…1 input level, for a meter: the largest recent sample, falling over about a third of a second.
    public var level: Double
    /// 0…1 bass intensity against a slow running peak (drop sensing).
    public var energy: Double
    /// True loudness in dBFS: RMS of the mono mix, the higher of its average over the last 0.4 s and
    /// over the last second of sound (fast up, slow down). Silent audio is
    /// left out of the average, so the value stays where it was while nothing plays.
    /// `AudioAnalysisStatus.noSound` before any sound.
    public var loudness: Double
    /// True level below 150 Hz in dBFS, as it goes with `loudness`: on steady music the RMS over the
    /// last half second of sound, silent audio left out.
    public var bass: Double
    /// Nothing is playing: the level of the last 50 ms is under −45 dBFS. Ends above −40 dBFS.
    public var silent: Bool

    /// What `loudness` and `bass` read before any sound was heard.
    public static let noSound = -120.0

    public init(
        bpm: Double?, locked: Bool, level: Double, energy: Double,
        loudness: Double = AudioAnalysisStatus.noSound, bass: Double = AudioAnalysisStatus.noSound, silent: Bool = true
    ) {
        self.bpm = bpm
        self.locked = locked
        self.level = level
        self.energy = energy
        self.loudness = loudness
        self.bass = bass
        self.silent = silent
    }
}

/// Follows the tempo and the beats of music from its audio. Pure: no audio hardware, no clock of
/// its own. Feed it mono buffers of any size from one queue; it is a value, not thread-safe.
///
/// Stages, each about 10 ms of audio at a time: `OnsetDetector` (two-band onset strength),
/// `TempoEstimator` + `TempoFollower` (autocorrelation over 8 s, twice a second, with
/// hysteresis), `BeatTracker` (beat grid with a gentle phase lock), `EnergyMeter` (bass against
/// its own peak) and `SoundMeter` (true loudness, bass and silence).
///
/// The tempo is searched in `bpmRange` only. With the default 100…190 a half-time dubstep pattern
/// at 140 reads as 140 (70 is not a candidate). Music outside the range usually reads as its
/// double or half inside it (85 BPM hip hop as 170), less reliably than music inside it.
public struct AudioBeatAnalyzer: Sendable {
    /// Seconds of onset history the tempo is measured on.
    static let historySeconds = 8.0
    /// Seconds between tempo and phase measurements.
    static let measureInterval = 0.5
    /// Seconds from the start of a drum hit to the frame its onset is counted in: the hop that
    /// contains it, plus the filters. Measured with synthetic kicks; real ones differ by a few ms.
    static let onsetLatency = 0.011
    /// A change of the tempo between two measurements (BPM) that is more than measurement noise.
    static let tempoMove = 0.15
    /// A buffer time further than this from the expected one is a gap, not jitter.
    static let clockTolerance = 0.05

    private let sampleRate: Double
    private let bpmRange: ClosedRange<Double>
    private let hop: Int
    private let frameRate: Double
    private let measureEvery: Int

    private var onsets: OnsetDetector
    private var meter: EnergyMeter
    private var sound: SoundMeter
    /// Onset strength of the kick band and of the bright band.
    private var lowHistory: OnsetHistory
    private var highHistory: OnsetHistory
    private var estimator: TempoEstimator
    private var follower = TempoFollower()
    private var tracker: BeatTracker

    /// Samples consumed so far.
    private var sampleCount = 0
    /// Caller time of sample 0, from the buffer times; nil before the first buffer.
    private var clockOrigin: TimeInterval?

    public init(sampleRate: Double, bpmRange: ClosedRange<Double> = 100...190) {
        let rate = sampleRate.isFinite ? min(max(sampleRate, 8000), 384_000) : 44_100
        let low = min(max(bpmRange.lowerBound.isFinite ? bpmRange.lowerBound : 100, 40), 280)
        let high = min(max(bpmRange.upperBound.isFinite ? bpmRange.upperBound : 190, low + 10), 300)
        self.sampleRate = rate
        self.bpmRange = low...high
        hop = max(1, Int((rate * 0.01).rounded()))
        frameRate = rate / Double(hop)
        measureEvery = max(1, Int((Self.measureInterval * frameRate).rounded()))
        let capacity = Int((Self.historySeconds * frameRate).rounded())
        onsets = OnsetDetector(sampleRate: rate, hop: hop)
        meter = EnergyMeter(frameRate: frameRate)
        sound = SoundMeter(frameRate: frameRate)
        lowHistory = OnsetHistory(capacity: capacity)
        highHistory = lowHistory
        estimator = TempoEstimator(frameRate: frameRate, range: low...high, capacity: capacity)
        tracker = BeatTracker(frameRate: frameRate, slowestBPM: low)
    }

    public var status: AudioAnalysisStatus {
        AudioAnalysisStatus(
            bpm: follower.bpm, locked: follower.bpm != nil && tracker.locked, level: meter.level, energy: meter.energy,
            loudness: sound.loudness, bass: sound.bass, silent: sound.silent)
    }

    /// Back to the state after `init`: no tempo, no history, no sound, beat count 0.
    public mutating func reset() {
        self = AudioBeatAnalyzer(sampleRate: sampleRate, bpmRange: bpmRange)
    }

    /// Mono samples; `time` is the time of the first sample in seconds on any monotonic clock.
    ///
    /// Returns the beats that became known with these samples (usually none or one). Beat times
    /// are counted in samples from the buffer times, so they do not depend on how the audio is
    /// cut into buffers.
    public mutating func process(_ samples: [Float], at time: TimeInterval) -> [AudioBeatEvent] {
        guard !samples.isEmpty else { return [] }
        alignClock(to: time, duration: Double(samples.count) / sampleRate)
        var events: [AudioBeatEvent] = []
        var index = 0
        while index < samples.count {
            // The array converts to a pointer for the duration of the call.
            let step = onsets.consume(samples, from: index, count: samples.count)
            index += step.used
            if let frame = step.frame { advance(frame, events: &events) }
        }
        sampleCount += samples.count
        return events
    }

    /// Keeps `clockOrigin` on the buffer times: slow drift between the audio clock and the caller's
    /// clock is followed smoothly, a gap (dropped audio) moves it at once.
    private mutating func alignClock(to time: TimeInterval, duration: Double) {
        let implied = time - Double(sampleCount) / sampleRate
        guard let origin = clockOrigin, time.isFinite else {
            if time.isFinite { clockOrigin = implied }
            return
        }
        let difference = implied - origin
        if abs(difference) > Self.clockTolerance {
            clockOrigin = implied
        } else {
            clockOrigin = origin + difference * min(1, duration / 2)
        }
    }

    private mutating func advance(_ frame: OnsetFrame, events: inout [AudioBeatEvent]) {
        meter.add(frame)
        sound.add(frame)
        lowHistory.append(frame.low)
        highHistory.append(frame.high)
        let due = lowHistory.total % measureEvery == 0
        if due, let measurement = estimator.measure(low: lowHistory, high: highHistory, near: follower.bpm) {
            let before = follower.bpm
            let outcome = follower.update(measurement, holding: tracker.locked && tracker.confirmation == 0)
            if let bpm = follower.bpm {
                let period = 60 / bpm * frameRate
                // A tempo on the move (the fader) is followed closely, not held against.
                if let before, abs(bpm - before) > Self.tempoMove { tracker.loosen() }
                if outcome == .unreliable {
                    tracker.hold(newest: lowHistory.total - 1, period: period)
                } else {
                    tracker.correct(low: lowHistory, high: highHistory, period: period, restart: outcome == .jumped)
                }
            }
        }
        guard let bpm = follower.bpm, let origin = clockOrigin else { return }
        let period = 60 / bpm * frameRate
        while let beat = tracker.popBeat(upTo: lowHistory.total - 1, period: period) {
            // Frame n is complete after (n + 1) hops.
            let samplePosition = (beat.position + 1) * Double(hop)
            let beatTime = origin + samplePosition / sampleRate - Self.onsetLatency
            events.append(AudioBeatEvent(bpm: bpm, time: beatTime, beatIndex: beat.index))
        }
    }
}
