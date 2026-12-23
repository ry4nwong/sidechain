import Foundation

/// "Hold still when the music stops": when the engine may hold the lights still in a silence.
public enum StillInSilence {
    /// What `LightEngine.setStillInSilence` is given. The lights hold still only when the user's
    /// switch is on, Listen is the beat source and is running (no other source knows whether music
    /// plays), and the scene editor is closed (a scene is drawn and tried without music).
    /// - Parameters:
    ///   - switchOn: `Preferences.stillInSilence`.
    ///   - listening: the listener is open and running.
    ///   - editing: the scene editor is open.
    public static func allowed(switchOn: Bool, beatSource: BeatSource, listening: Bool, editing: Bool) -> Bool {
        switchOn && beatSource == .audio && listening && !editing
    }
}

/// Tells the engine about silence only when it begins or ends. The listener asks a hundred times a
/// second on its analysis queue; the engine hears about it a few times per track.
public struct SilenceEdges: Sendable {
    /// The answer last reported. False before any: the engine starts without silence.
    public private(set) var silent = false

    public init() {}

    /// - Returns: `silent` when it differs from the answer last reported, otherwise nil.
    public mutating func take(_ silent: Bool) -> Bool? {
        guard silent != self.silent else { return nil }
        self.silent = silent
        return silent
    }

    /// The listener closes: a silence that was reported ends, so the lights never stay still after
    /// listening stopped.
    public mutating func close() -> Bool? { take(false) }
}

/// What the Auto panel says next to its meter.
public enum SoundLevelStatus: Equatable, Sendable {
    /// Nothing plays (or Listen hears nothing at all). `still`: the lights are held still meanwhile.
    case noSound(still: Bool)
    /// Music: the meter in percent and the part of the track Auto reads.
    case music(percent: Int, level: AutoLevel)

    /// - Parameters:
    ///   - hearing: Listen hears sound that is not silence.
    ///   - still: the lights hold still in a silence (`StillInSilence.allowed`).
    ///   - meter: 0…1 on the meter (`SoundReading.level`).
    ///   - level: the part of the track Auto reads.
    public init(hearing: Bool, still: Bool, meter: Double, level: AutoLevel) {
        self = hearing ? .music(percent: SoundLevelWording.percent(meter), level: level) : .noSound(still: still)
    }

    /// The part of the track to highlight on the meter; nil while there is no music to judge.
    public var level: AutoLevel? {
        if case .music(_, let level) = self { return level }
        return nil
    }

    /// "62 % · Build", "Still · no sound", "No sound".
    public var label: String {
        switch self {
        case .noSound(still: true): return String(localized: "Still · no sound")
        case .noSound(still: false): return String(localized: "No sound")
        // The percent sign stays out of the localized text: there it would be a format character.
        case .music(let percent, let level): return "\(percent) % · \(level.label)"
        }
    }
}

/// Numbers of the loudness meter as the screen writes them.
public enum SoundLevelWording {
    /// A meter position 0…1 in whole percent. A value that is not a number reads 0.
    public static func percent(_ level: Double) -> Int {
        guard level.isFinite else { return 0 }
        return Int((min(1, max(0, level)) * 100).rounded())
    }

    /// A threshold in percent of the meter and in decibels below full scale: "80 % · −6 dB".
    public static func threshold(_ level: Double) -> String {
        let decibels = Int(SoundReading.decibels(level: level).rounded())
        // A true minus sign, and no sign at all on zero.
        let text = decibels < 0 ? "−\(-decibels)" : "0"
        return "\(percent(level)) % · \(text) dB"
    }
}
