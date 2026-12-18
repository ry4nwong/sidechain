import Foundation
import RaysTempo

/// The beat timeline "Listen" drives: in the app, the Ableton Link session (`LinkTempoSource`).
/// Every method is called on the audio analysis queue, so an implementation must be thread-safe.
/// Times are seconds on the Mac's host clock, the clock of the audio buffers.
protocol AudioBeatTimeline: AnyObject, Sendable {
    /// The timeline's tempo and the beat position it has at `time`; nil when there is none to read.
    func reading(atHostTime time: TimeInterval) -> AudioBeatFollower.LinkReading?
    /// Sets the tempo and puts beat `beatInBar` (1...4) of a bar on `time`.
    func followBeat(bpm: Double, beatInBar: Int, atHostTime time: TimeInterval)
    /// A beat was heard that the timeline already has: nothing moves, the external beat is alive.
    func confirmExternalBeat()
}

/// From mono audio to beats on the timeline: the analyser, the follower and the user's offset.
/// No Core Audio in here: `AudioTapListener` feeds it, and it can be run on audio from anywhere.
///
/// How time flows: `time` of `process` is the host time of the first sample, in seconds. The
/// analyser counts beats in samples from there, so a beat's time is on the same clock, already
/// moved back by the analyser's detection delay. The follower adds the user's offset, and the
/// timeline (Link) gets that time; `LinkTempoSource` turns the seconds into Link's microseconds.
///
/// `@unchecked Sendable`: every stored property is only read or written while holding `lock`.
/// `process` runs on the tap's analysis queue; `restart`, `setOffset` and `setTimeline` come from
/// the main thread. The lock is held while one block of audio (about 10 ms of it) is analysed,
/// which takes far less than a millisecond, and while the timeline is told about a beat, so a
/// restart or a new offset never lands in the middle of a decision. The timeline takes its own
/// lock inside and never calls back into this class, so the two locks cannot deadlock.
final class AudioBeatPipeline: @unchecked Sendable {
    private let lock = NSLock()
    /// Built for the sample rate of the audio that arrives; nil until the first block after a restart.
    private var analyzer: AudioBeatAnalyzer?
    private var sampleRate = 0.0
    private var follower = AudioBeatFollower()
    private var offsetMs = 0.0
    private var timeline: AudioBeatTimeline?

    func setTimeline(_ new: AudioBeatTimeline?) {
        lock.lock()
        timeline = new
        lock.unlock()
    }

    /// "Lights earlier / later" in milliseconds; positive puts the lights later.
    func setOffset(_ milliseconds: Double) {
        lock.lock()
        offsetMs = milliseconds
        lock.unlock()
    }

    /// Forgets the tempo, the beats and the bar count: the next audio is other audio (a new
    /// output, a new channel pair, a new sample rate, or listening that starts again).
    func restart() {
        lock.lock()
        analyzer = nil
        follower.reset()
        lock.unlock()
    }

    /// Analyses one block of mono audio and passes the beats it completes on to the timeline.
    /// - Parameters:
    ///   - time: host time of `samples[0]` in seconds.
    ///   - rate: frames per second. A new rate builds a new analyser (its rate is fixed).
    /// - Returns: what the analyser hears after this block.
    func process(_ samples: [Float], at time: TimeInterval, sampleRate rate: Double) -> AudioAnalysisStatus {
        lock.lock()
        defer { lock.unlock() }
        if analyzer == nil || rate != sampleRate {
            analyzer = AudioBeatAnalyzer(sampleRate: rate)
            sampleRate = rate
            follower.reset()
        }
        let events = analyzer?.process(samples, at: time) ?? []
        let status = analyzer?.status ?? AudioAnalysisStatus(bpm: nil, locked: false, level: 0, energy: 0)
        guard let timeline else { return status }
        // Beats are reported whenever a tempo is known, also while coasting: the follower only
        // lets them through while the analyser is locked.
        for event in events {
            let decision = follower.decide(event, locked: status.locked, offsetMs: offsetMs) { timeline.reading(atHostTime: $0) }
            switch decision {
            case .ignore: break
            case .inStep: timeline.confirmExternalBeat()
            case .follow(let beat): timeline.followBeat(bpm: beat.bpm, beatInBar: beat.beatInBar, atHostTime: beat.time)
            }
        }
        return status
    }
}
