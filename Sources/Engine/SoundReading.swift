import Foundation

/// What the listener hears, as Auto and the engine need it: true levels, not a ratio.
///
/// `loudness` and `bass` are in dBFS (0 = full scale). The meter the user sees is `level`: 0 at
/// `scaleFloor`, 1 at full scale, linear in decibels, so a threshold means the same on every track.
public struct SoundReading: Equatable, Sendable {
    /// The bottom of the meter in dBFS: quieter than this reads 0.
    public static let scaleFloor = -30.0
    /// Bass counts as present from this many decibels under the loudness…
    public static let bassEnters = 8.0
    /// …and, once present, until it is this many decibels under it.
    public static let bassLeaves = 11.0

    /// RMS of the mono mix in dBFS, fast up and slow down: the higher of its average over the last
    /// 0.4 s and over the last second of sound (`SoundMeter`).
    public var loudness: Double
    /// The level of the bass (below 150 Hz) that goes with `loudness`, dBFS: on steady music its RMS
    /// over the last half second of sound.
    public var bass: Double
    /// Nothing is playing.
    public var silent: Bool

    public init(loudness: Double, bass: Double, silent: Bool) {
        self.loudness = loudness
        self.bass = bass
        self.silent = silent
    }

    /// No sound at all: what is known before the listener reports.
    public static let none = SoundReading(loudness: -120, bass: -120, silent: true)

    /// 0…1 on the meter. A value that is not a number reads 0.
    public var level: Double { Self.level(decibels: loudness) }

    /// The meter position of a level in dBFS.
    public static func level(decibels: Double) -> Double {
        guard decibels.isFinite else { return 0 }
        return min(1, max(0, 1 - decibels / scaleFloor))
    }

    /// The level in dBFS of a meter position 0…1.
    public static func decibels(level: Double) -> Double {
        guard level.isFinite else { return scaleFloor }
        return scaleFloor * (1 - min(1, max(0, level)))
    }

    /// The bass carries the music: a kick or a bass line, not a build or a breakdown without one.
    /// Never while nothing plays.
    /// - Parameter wasPresent: the answer for the reading before, so a bass that hovers around the
    ///   limit keeps its answer.
    public func bassPresent(wasPresent: Bool) -> Bool {
        guard !silent, loudness.isFinite, bass.isFinite else { return false }
        return bass >= loudness - (wasPresent ? Self.bassLeaves : Self.bassEnters)
    }
}
