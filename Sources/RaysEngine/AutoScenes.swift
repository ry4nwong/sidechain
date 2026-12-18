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

/// Where the levels of Auto begin, on the 0…1 scale of the bass energy. The user moves the two
/// rising thresholds; the two falling ones follow them, lower, so a reading that hovers around one
/// threshold keeps its level. Values are kept to hundredths. Saved in the preferences.
public struct AutoThresholds: Codable, Equatable, Sendable {
    /// Both thresholds stay inside this range.
    public static let range = 0.05...0.95
    /// "Drop starts at" is at least this far above "Medium starts at".
    public static let minimumGap = 0.10
    /// Loud ends this far below "Drop starts at", medium this far below "Medium starts at".
    public static let loudFallback = 0.20
    public static let mediumFallback = 0.15
    /// The falling thresholds never go below this, so silence always ends a level.
    public static let lowestFall = 0.02

    /// "Medium starts at": quiet becomes medium at this energy.
    public private(set) var medium = 0.35
    /// "Drop starts at": quiet or medium becomes loud at this energy, at once.
    public private(set) var drop = 0.70

    public init() {}

    /// Values outside the range are limited, and `drop` is raised to stay `minimumGap` above `medium`.
    public init(medium: Double, drop: Double) {
        setDrop(drop)
        setMedium(medium)
    }

    /// Moves "Medium starts at"; "Drop starts at" is pushed up when it would be too close.
    public mutating func setMedium(_ value: Double) {
        let top = Self.range.upperBound - Self.minimumGap
        medium = Self.hundredths(min(max(value.isFinite ? value : 0.35, Self.range.lowerBound), top))
        drop = Self.hundredths(max(drop, medium + Self.minimumGap))
    }

    /// Moves "Drop starts at"; "Medium starts at" is pushed down when it would be too close.
    public mutating func setDrop(_ value: Double) {
        let bottom = Self.range.lowerBound + Self.minimumGap
        drop = Self.hundredths(min(max(value.isFinite ? value : 0.70, bottom), Self.range.upperBound))
        medium = Self.hundredths(min(medium, drop - Self.minimumGap))
    }

    /// Loud ends below this energy: `loudFallback` under `drop`, never under `lowestFall`, and
    /// always under `drop` itself.
    public var leaveLoud: Double { Self.fall(from: drop, by: Self.loudFallback) }

    /// Medium (or loud) becomes quiet below this energy: `mediumFallback` under `medium`, never
    /// under `lowestFall`, and always under `medium` itself.
    public var leaveMedium: Double { Self.fall(from: medium, by: Self.mediumFallback) }

    private static func fall(from rise: Double, by distance: Double) -> Double {
        let floored = max(lowestFall, rise - distance)
        return hundredths(min(floored, rise - 0.01))
    }

    private static func hundredths(_ value: Double) -> Double { (value * 100).rounded() / 100 }

    /// The level `energy` points at when `current` is playing: up at the rising thresholds, down
    /// at the falling ones.
    public func level(for energy: Double, from current: AutoLevel) -> AutoLevel {
        if energy >= drop { return .loud }
        switch current {
        case .quiet:
            return energy >= medium ? .medium : .quiet
        case .medium:
            return energy < leaveMedium ? .quiet : .medium
        case .loud:
            if energy >= leaveLoud { return .loud }
            return energy < leaveMedium ? .quiet : .medium
        }
    }

    enum CodingKeys: String, CodingKey { case medium, drop }

    /// A threshold that is missing or not a number keeps its default; both are limited like moved ones.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AutoThresholds()
        let savedMedium = (try? c.decodeIfPresent(Double.self, forKey: .medium)) ?? d.medium
        let savedDrop = (try? c.decodeIfPresent(Double.self, forKey: .drop)) ?? d.drop
        self.init(medium: savedMedium, drop: savedDrop)
    }
}

/// Auto: decides from the music's bass energy which of three levels should play.
///
/// `energy` is the 0…1 value the Listen beat source reports (the bass against the loudest bass heard
/// recently): about 0.2 in an intro, near 1 in a drop, under 0.15 in a breakdown. The level goes up
/// at a higher value than it comes down (see `AutoThresholds`). A change is asked for once the new
/// level has held for `holdBeats`, and no sooner than `minimumBeatsBetweenChanges` after the
/// previous one. Only the way up to loud is immediate, so a drop is never late.
///
/// Pure: it only says which level to switch to; `ShowSession` starts the level's pad.
public struct AutoScenes: Sendable {
    /// A new level must hold this many beats before it is asked for.
    public static let holdBeats = 2.0
    /// Beats between two automatic changes (the jump to loud does not wait for them).
    public static let minimumBeatsBetweenChanges = 8.0

    /// Where the levels begin. Moving them changes nothing by itself: the next readings are judged
    /// with the new values, with the usual hold.
    public var thresholds: AutoThresholds
    /// The level last asked for (or set by `reset`).
    public private(set) var level: AutoLevel = .quiet
    /// The level the energy points at while it differs from `level`, and the beat it started on.
    private var candidate: AutoLevel?
    private var candidateBeat = 0.0
    /// Beat of the previous change; nil before the first one and after a reset.
    private var lastChangeBeat: Double?

    public init(thresholds: AutoThresholds = AutoThresholds()) { self.thresholds = thresholds }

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
        let target = thresholds.level(for: energy, from: level)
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

    /// Auto starts on music it has not been following: goes to the level of this energy with no
    /// memory of the level before, of a hold in progress or of the last change.
    public mutating func reset(to energy: Double) {
        level = thresholds.level(for: energy.isFinite ? energy : 0, from: .quiet)
        candidate = nil
        lastChangeBeat = nil
    }

    private mutating func change(to next: AutoLevel, beat: Double) -> AutoLevel {
        level = next
        candidate = nil
        lastChangeBeat = beat
        return next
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
