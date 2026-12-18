import Foundation
import RaysCore

/// How loud the music is for Auto, from its bass energy.
public enum AutoLevel: Int, CaseIterable, Sendable {
    case quiet, medium, loud

    /// "Quiet", "Medium", "Loud": the word shown next to the Auto control.
    public var label: String {
        switch self {
        case .quiet: return String(localized: "Quiet")
        case .medium: return String(localized: "Medium")
        case .loud: return String(localized: "Loud")
        }
    }
}

/// The pad of the selected bank each level plays. Saved in the preferences.
public struct AutoScenePads: Codable, Equatable, Sendable {
    public var quiet: SceneID
    public var medium: SceneID
    public var loud: SceneID

    /// Pad 1 for the quiet parts, pad 3 for the medium ones, pad 6 (Drop) for the loud ones.
    public init(quiet: SceneID = .ambra, medium: SceneID = .pulse, loud: SceneID = .respiro) {
        self.quiet = quiet; self.medium = medium; self.loud = loud
    }

    public subscript(level: AutoLevel) -> SceneID {
        get {
            switch level {
            case .quiet: return quiet
            case .medium: return medium
            case .loud: return loud
            }
        }
        set {
            switch level {
            case .quiet: quiet = newValue
            case .medium: medium = newValue
            case .loud: loud = newValue
            }
        }
    }

    enum CodingKeys: String, CodingKey { case quiet, medium, loud }

    /// A pad that is missing or unknown keeps its default; the other two are still read.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AutoScenePads()
        quiet = (try? c.decodeIfPresent(SceneID.self, forKey: .quiet)) ?? d.quiet
        medium = (try? c.decodeIfPresent(SceneID.self, forKey: .medium)) ?? d.medium
        loud = (try? c.decodeIfPresent(SceneID.self, forKey: .loud)) ?? d.loud
    }
}

/// Auto: decides from the music's bass energy which of three levels should play.
///
/// `energy` is the 0…1 value the Listen beat source reports (the bass against the loudest bass heard
/// recently): about 0.2 in an intro, near 1 in a drop, under 0.15 in a breakdown. The level goes up
/// at a higher value than it comes down, so a reading that hovers around one threshold keeps its
/// level. A change is asked for once the new level has held for `holdBeats`, and no sooner than
/// `minimumBeatsBetweenChanges` after the previous one. Only the way up to loud is immediate, so a
/// drop is never late.
///
/// Pure: it only says which level to switch to; `ShowSession` starts the level's pad.
public struct AutoScenes: Sendable {
    /// Quiet becomes medium at this energy.
    public static let upToMedium = 0.35
    /// Quiet or medium becomes loud at this energy, at once.
    public static let upToLoud = 0.70
    /// Loud ends below this energy.
    public static let downFromLoud = 0.50
    /// Medium (or loud) becomes quiet below this energy.
    public static let downFromMedium = 0.20
    /// A new level must hold this many beats before it is asked for.
    public static let holdBeats = 2.0
    /// Beats between two automatic changes (the jump to loud does not wait for them).
    public static let minimumBeatsBetweenChanges = 8.0

    /// The level last asked for (or set by `reset`).
    public private(set) var level: AutoLevel = .quiet
    /// The level the energy points at while it differs from `level`, and the beat it started on.
    private var candidate: AutoLevel?
    private var candidateBeat = 0.0
    /// Beat of the previous change; nil before the first one and after a reset.
    private var lastChangeBeat: Double?

    public init() {}

    /// Feed about ten times a second with the energy heard and the beat position of the timeline.
    /// - Parameter active: false while there is no music to judge (no locked beat, no sound, another
    ///   beat source). Nothing changes then, and a hold in progress starts again afterwards.
    /// - Returns: the level to switch to, or nil. `level` is already that level on return.
    public mutating func update(energy: Double, beat: Double, active: Bool) -> AutoLevel? {
        guard active, energy.isFinite, beat.isFinite else {
            candidate = nil
            return nil
        }
        // A timeline that jumped back (a new bar count) must not make a wait look finished.
        if let last = lastChangeBeat, beat < last { lastChangeBeat = beat }
        let target = Self.level(for: energy, from: level)
        guard target != level else {
            candidate = nil
            return nil
        }
        if target == .loud { return change(to: .loud, beat: beat) }
        if candidate != target || beat < candidateBeat {
            candidate = target
            candidateBeat = beat
        }
        guard beat - candidateBeat >= Self.holdBeats else { return nil }
        if let last = lastChangeBeat, beat - last < Self.minimumBeatsBetweenChanges { return nil }
        return change(to: target, beat: beat)
    }

    /// Auto is switched on (or takes over again): goes to the level of this energy with no memory
    /// of the level before, of a hold in progress or of the last change.
    public mutating func reset(to energy: Double) {
        level = Self.level(for: energy.isFinite ? energy : 0, from: .quiet)
        candidate = nil
        lastChangeBeat = nil
    }

    private mutating func change(to next: AutoLevel, beat: Double) -> AutoLevel {
        level = next
        candidate = nil
        lastChangeBeat = beat
        return next
    }

    /// The level `energy` points at when `current` is playing: up at the higher thresholds, down
    /// at the lower ones.
    static func level(for energy: Double, from current: AutoLevel) -> AutoLevel {
        if energy >= upToLoud { return .loud }
        switch current {
        case .quiet:
            return energy >= upToMedium ? .medium : .quiet
        case .medium:
            return energy < downFromMedium ? .quiet : .medium
        case .loud:
            if energy >= downFromLoud { return .loud }
            return energy < downFromMedium ? .quiet : .medium
        }
    }
}

/// What the Auto control says next to its name.
public enum AutoScenesStatus: Equatable, Sendable {
    /// Auto is off: the user picks the scenes.
    case off
    /// On, but the beat source is not Listen: there is no music to follow.
    case needsListen
    /// On with Listen, but no steady beat or no sound yet: the scene stays as it is.
    case waiting
    /// On and following the music at this level.
    case following(AutoLevel)

    /// - Parameters:
    ///   - listening: the beat source is Listen.
    ///   - hearing: Listen has a locked beat and sound is arriving.
    public init(on: Bool, listening: Bool, hearing: Bool, level: AutoLevel) {
        if !on {
            self = .off
        } else if !listening {
            self = .needsListen
        } else {
            self = hearing ? .following(level) : .waiting
        }
    }

    public var label: String {
        switch self {
        case .off: return String(localized: "Off")
        case .needsListen: return String(localized: "Needs Listen")
        case .waiting: return String(localized: "Waiting for music")
        case .following(let level): return level.label
        }
    }
}
