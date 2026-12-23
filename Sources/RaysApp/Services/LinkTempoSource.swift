import Foundation
import LinkBridge
import RaysTempo

/// TempoSource backed by the real Ableton Link SDK (via LinkBridge).
/// Link is enabled automatically; with zero peers its timeline runs locally and the UI says so.
/// Tempo is only committed on explicit user action (tap / ± / field).
final class LinkTempoSource: TempoSource, @unchecked Sendable {
    private let lock = NSLock()
    private var lastExternalBeat: TimeInterval = -.infinity
    private var link: OpaquePointer?
    private let fallback: LocalTempoClock
    static let quantum = 4.0
    static let sourceID = "link"
    static let descriptor = TempoSourceRegistry.Descriptor(id: sourceID, name: "Ableton Link") { LinkTempoSource(bpm: $0) }

    init(bpm: Double = 120) {
        let initialBPM = TempoRange.clamp(bpm)
        fallback = LocalTempoClock(bpm: initialBPM)
        link = ls_link_create(initialBPM)
        if let link { ls_link_set_enabled(link, true) }
    }

    func capture() -> TempoSnapshot {
        lock.lock(); defer { lock.unlock() }
        guard let link else { return fallback.capture() }
        let s = ls_link_capture(link, Self.quantum)
        return TempoSnapshot(
            bpm: s.tempo, beat: s.beat, phase: s.phase, isPlaying: s.isPlaying,
            peers: Int(s.numPeers), kind: .link, linkEnabled: s.isEnabled,
            startStopSync: s.isStartStopSyncEnabled,
            externalClock: ProcessInfo.processInfo.systemUptime - lastExternalBeat < 2)
    }

    func setTempo(_ bpm: Double) {
        lock.lock(); defer { lock.unlock() }
        let clamped = TempoRange.clamp(bpm)
        if let link { ls_link_set_tempo(link, clamped) } else { fallback.setTempo(clamped) }
    }

    /// Feeds one validated external beat into the real Link session (`beatInBar` 1...4), at "now".
    func followBeat(bpm: Double, beatInBar: Int) {
        lock.lock(); defer { lock.unlock() }
        guard let link, bpm.isFinite, (20...400).contains(bpm), (1...4).contains(beatInBar) else { return }
        lastExternalBeat = ProcessInfo.processInfo.systemUptime
        ls_link_follow_beat(link, TempoRange.clamp(bpm), Int32(beatInBar - 1))
    }

    /// Feeds one beat that fell (or will fall) at `time` into the Link session: "Listen" hears a
    /// beat a few tens of milliseconds after it played, and the user's offset can put it later.
    ///
    /// `time` is in seconds on the Mac's host clock (`ProcessInfo.systemUptime`, Core Audio host
    /// times in seconds). Link's clock is the same clock in microseconds, so the time is multiplied
    /// by one million. Ignored unless everything is finite, `bpm` is 20...400, `beatInBar` is 1...4
    /// and `time` is within 2 s of now (`AudioBeatFollower.Follow.linkMicros`).
    func followBeat(bpm: Double, beatInBar: Int, atHostTime time: TimeInterval) {
        lock.lock(); defer { lock.unlock() }
        let now = ProcessInfo.processInfo.systemUptime
        let beat = AudioBeatFollower.Follow(bpm: bpm, beatInBar: beatInBar, time: time)
        guard let link, let micros = beat.linkMicros(now: now) else { return }
        lastExternalBeat = now
        ls_link_follow_beat_at(link, TempoRange.clamp(bpm), Int32(beatInBar - 1), micros)
    }

    /// Link's tempo and the beat its timeline has at `time` (host clock seconds, near now). The
    /// timeline is a straight line, so the beat is the captured one moved by the time between.
    func reading(atHostTime time: TimeInterval) -> AudioBeatFollower.LinkReading? {
        lock.lock(); defer { lock.unlock() }
        guard let link else { return nil }
        let s = ls_link_capture(link, Self.quantum)
        let elapsed = time - Double(s.hostTimeMicros) / 1_000_000
        return AudioBeatFollower.LinkReading(bpm: s.tempo, beat: s.beat + elapsed * s.tempo / 60)
    }

    /// An external beat arrived that the timeline already agrees with: keeps `externalClock` true
    /// without committing anything to Link, so a steady track does not re-pin the session on
    /// every beat.
    func confirmExternalBeat() {
        lock.lock(); defer { lock.unlock() }
        guard link != nil else { return }
        lastExternalBeat = ProcessInfo.processInfo.systemUptime
    }

    func setStartStopSync(_ enabled: Bool) {
        lock.lock(); defer { lock.unlock() }
        if let link { ls_link_set_start_stop_sync(link, enabled) }
    }

    /// Call after the engine is stopped.
    func clearExternalClock() {
        lock.lock(); defer { lock.unlock() }
        lastExternalBeat = -.infinity
    }

    func close() {
        lock.lock(); defer { lock.unlock() }
        if let link { ls_link_destroy(link) }
        link = nil
    }
}

/// "Listen" drives the Link session from the audio analysis queue; every call takes `lock`.
extension LinkTempoSource: AudioBeatTimeline {}
