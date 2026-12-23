import Foundation
import SidechainCore

/// The part of a track Auto hears, from its true loudness and its bass: a breakdown (`quiet`), a
/// build (`medium`) or a drop (`loud`).
public enum AutoLevel: Int, CaseIterable, Sendable {
    case quiet, medium, loud

    /// "Breakdown", "Build", "Drop": the word shown next to the Auto control.
    public var label: String {
        switch self {
        case .quiet: return String(localized: "Breakdown")
        case .medium: return String(localized: "Build")
        case .loud: return String(localized: "Drop")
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

/// Where the levels of Auto begin, on the meter of the true loudness (`SoundReading.level`: 0 at
/// −30 dBFS, 1 at full scale, linear in decibels). The user moves the two rising thresholds; the two
/// falling ones follow them, lower, so a reading that hovers around one threshold keeps its level.
/// Values are kept to hundredths. Saved in the preferences.
public struct AutoThresholds: Codable, Equatable, Sendable {
    /// Both thresholds stay inside this range.
    public static let range = 0.05...0.95
    /// "Drop starts at" is at least this far above "Build starts at".
    public static let minimumGap = 0.03
    /// Loud ends this far below "Drop starts at" (2 dB), medium this far below "Build starts at" (3 dB).
    public static let loudFallback = 0.07
    public static let mediumFallback = 0.10
    /// The falling thresholds never go below this, so the bottom of the meter always ends a level.
    public static let lowestFall = 0.02
    /// Where the thresholds start: −11 dBFS and −6 dBFS.
    public static let defaultMedium = 0.63
    public static let defaultDrop = 0.80

    /// "Build starts at": quiet becomes medium at this level.
    public private(set) var medium = AutoThresholds.defaultMedium
    /// "Drop starts at": quiet or medium becomes loud at this level, at once, when the bass is there.
    public private(set) var drop = AutoThresholds.defaultDrop

    public init() {}

    /// Values outside the range are limited, and `drop` is raised to stay `minimumGap` above `medium`.
    public init(medium: Double, drop: Double) {
        setDrop(drop)
        setMedium(medium)
    }

    /// Moves "Build starts at"; "Drop starts at" is pushed up when it would be too close.
    public mutating func setMedium(_ value: Double) {
        let top = Self.range.upperBound - Self.minimumGap
        medium = Self.hundredths(min(max(value.isFinite ? value : Self.defaultMedium, Self.range.lowerBound), top))
        drop = Self.hundredths(max(drop, medium + Self.minimumGap))
    }

    /// Moves "Drop starts at"; "Build starts at" is pushed down when it would be too close.
    public mutating func setDrop(_ value: Double) {
        let bottom = Self.range.lowerBound + Self.minimumGap
        drop = Self.hundredths(min(max(value.isFinite ? value : Self.defaultDrop, bottom), Self.range.upperBound))
        medium = Self.hundredths(min(medium, drop - Self.minimumGap))
    }

    /// One of the two thresholds, as a marker on the loudness meter.
    public enum Marker: Sendable, CaseIterable {
        /// "Build starts at".
        case medium
        /// "Drop starts at".
        case drop
    }

    public func value(of marker: Marker) -> Double { marker == .medium ? medium : drop }

    /// The marker a press at `position` on the meter (0…1) takes hold of: the nearer one. Exactly
    /// between the two it is "Build starts at".
    public func marker(nearest position: Double) -> Marker {
        abs(position - medium) <= abs(position - drop) ? .medium : .drop
    }

    /// Moves one marker, by the rules of `setMedium` and `setDrop`: the other is pushed along when
    /// the two would be too close.
    public mutating func set(_ marker: Marker, to value: Double) {
        switch marker {
        case .medium: setMedium(value)
        case .drop: setDrop(value)
        }
    }

    /// Loud ends below this level: `loudFallback` under `drop`, never under `lowestFall`, and
    /// always under `drop` itself.
    public var leaveLoud: Double { Self.fall(from: drop, by: Self.loudFallback) }

    /// Medium (or loud) becomes quiet below this level: `mediumFallback` under `medium`, never
    /// under `lowestFall`, and always under `medium` itself.
    public var leaveMedium: Double { Self.fall(from: medium, by: Self.mediumFallback) }

    private static func fall(from rise: Double, by distance: Double) -> Double {
        let floored = max(lowestFall, rise - distance)
        return hundredths(min(floored, rise - 0.01))
    }

    private static func hundredths(_ value: Double) -> Double { (value * 100).rounded() / 100 }

    /// The level a reading points at when `current` is playing: up at the rising thresholds, down
    /// at the falling ones. Loud needs the bass as well: as loud as a drop without it is medium (a
    /// build, or a drop whose bass was killed).
    /// - Parameters:
    ///   - level: 0…1 on the meter (`SoundReading.level`).
    ///   - bassPresent: the bass carries the music (`SoundReading.bassPresent(wasPresent:)`).
    public func level(for level: Double, bassPresent: Bool, from current: AutoLevel) -> AutoLevel {
        if bassPresent, level >= drop { return .loud }
        switch current {
        case .quiet:
            return level >= medium ? .medium : .quiet
        case .medium:
            return level < leaveMedium ? .quiet : .medium
        case .loud:
            if bassPresent, level >= leaveLoud { return .loud }
            return level < leaveMedium ? .quiet : .medium
        }
    }

    /// How far the music pushes Energy ("Energy boost"), 0…1: nothing at or below "Build
    /// starts at", everything at or above "Drop starts at", in a straight line between the two.
    /// A level that is not a number pushes nothing.
    public func drive(for level: Double) -> Double {
        guard level.isFinite else { return 0 }
        return min(1, max(0, (level - medium) / (drop - medium)))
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

/// Auto: decides from the music's true loudness and its bass which of three levels should play.
///
/// The reading is what the Listen beat source hears (`SoundReading`): the loudness of the last
/// second on a fixed meter, and whether the bass carries the music. A breakdown reads under "Build
/// starts at", a build above it, a drop above "Drop starts at" with bass. The level goes up at a
/// higher value than it comes down (see `AutoThresholds`).
///
/// - To loud: at once, so a drop is never late.
/// - Leaving loud: once the new level has held for `leaveLoudBeats`, however short the drop was.
/// - Down from medium to quiet: once quiet has held for `holdBeats`.
/// - Up from quiet to medium: once medium has held for `holdBeats`, and no sooner than
///   `minimumBeatsBetweenChanges` after the previous change, so a level that hovers around a
///   threshold changes the scene at most once in that many beats.
///
/// Silence is not a level: while nothing plays the level stays where the music left it.
///
/// Pure: it only says which level to switch to; `ShowSession` starts the level's pad.
public struct AutoScenes: Sendable {
    /// A new level must hold this many beats before it is asked for.
    public static let holdBeats = 2.0
    /// The level after loud must hold this many beats before it is asked for.
    public static let leaveLoudBeats = 1.0
    /// Beats from any change to the next step up from quiet to medium (the jump to loud and every way
    /// down do not wait for them).
    public static let minimumBeatsBetweenChanges = 8.0

    /// Where the levels begin. Moving them changes nothing by itself: the next readings are judged
    /// with the new values, with the usual hold.
    public var thresholds: AutoThresholds
    /// The level last asked for (or set by `reset`).
    public private(set) var level: AutoLevel = .quiet
    /// The bass carried the music in the last reading that was judged. Kept between readings, so a
    /// bass that hovers around its limit keeps its answer.
    public private(set) var bassPresent = false
    /// The level the reading points at while it differs from `level`, and the beat it started on.
    private var candidate: AutoLevel?
    private var candidateBeat = 0.0
    /// Beat of the previous change; nil before the first one and after a reset.
    private var lastChangeBeat: Double?
    /// The previous change was a level taken from outside (`take(level:)`), which has no beat: the
    /// beat of the next reading stands for it.
    private var lastChangeBeatIsNext = false

    public init(thresholds: AutoThresholds = AutoThresholds()) { self.thresholds = thresholds }

    /// Feed about thirty times a second with the reading of the listener and the beat position of the timeline.
    /// - Parameter active: false while there is no music to judge (no sound, another beat source).
    ///   Nothing changes then, nor while `sound.silent`, and a hold in progress starts again afterwards.
    /// - Returns: the level to switch to, or nil. `level` is already that level on return.
    public mutating func update(sound: SoundReading, beat: Double, active: Bool) -> AutoLevel? {
        if lastChangeBeatIsNext, beat.isFinite {
            lastChangeBeat = beat
            lastChangeBeatIsNext = false
        }
        guard active, !sound.silent, sound.loudness.isFinite, sound.bass.isFinite, beat.isFinite else {
            candidate = nil
            return nil
        }
        // A timeline that jumped back (a new bar count) must not make a wait look finished.
        if let last = lastChangeBeat, beat < last { lastChangeBeat = beat }
        bassPresent = sound.bassPresent(wasPresent: bassPresent)
        let target = thresholds.level(for: sound.level, bassPresent: bassPresent, from: level)
        guard target != level else {
            candidate = nil
            return nil
        }
        if target == .loud { return change(to: .loud, beat: beat) }
        if candidate != target || beat < candidateBeat {
            candidate = target
            candidateBeat = beat
        }
        let leavingLoud = level == .loud
        guard beat - candidateBeat >= (leavingLoud ? Self.leaveLoudBeats : Self.holdBeats) else { return nil }
        // Only the way up waits for the gap. On the way down the hold is enough: the end of a drop
        // passes through medium on its way to quiet, and must not be kept there for eight beats.
        let rising = target.rawValue > level.rawValue
        if rising, let last = lastChangeBeat, beat - last < Self.minimumBeatsBetweenChanges { return nil }
        return change(to: target, beat: beat)
    }

    /// Auto starts on music it has not been following: goes to the level of this reading with no
    /// memory of the level before, of the bass, of a hold in progress or of the last change.
    public mutating func reset(to sound: SoundReading) {
        bassPresent = sound.bassPresent(wasPresent: false)
        level = thresholds.level(for: sound.level, bassPresent: bassPresent, from: .quiet)
        candidate = nil
        lastChangeBeat = nil
        lastChangeBeatIsNext = false
    }

    /// Takes a level that was decided outside (rekordbox's bars): it becomes the level at once and
    /// every hold starts afresh. Returns true when the level changed.
    ///
    /// A later `update` goes on as after a change of its own: a hold in progress is forgotten, and
    /// the beats between two changes are counted from the first reading after this.
    public mutating func take(level next: AutoLevel) -> Bool {
        candidate = nil
        guard next != level else { return false }
        level = next
        lastChangeBeatIsNext = true
        return true
    }

    private mutating func change(to next: AutoLevel, beat: Double) -> AutoLevel {
        level = next
        candidate = nil
        lastChangeBeat = beat
        lastChangeBeatIsNext = false
        return next
    }
}

/// The listener's reading as the screen and Auto get it. The listener reports thirty times a second;
/// a new reading replaces the one kept only when it would look different: the meter moved by a
/// hundredth, the silence began or ended, or the bass came or went. A steady track therefore
/// redraws nothing.
public struct HeardSound: Equatable, Sendable {
    /// The meter must move this far for a reading to replace the one kept.
    public static let step = 0.01

    /// The reading kept: `SoundReading.none` until the first one.
    public private(set) var sound = SoundReading.none
    /// The bass carries the music, judged on every reading that is not silent, taken or not (see
    /// `SoundReading.bassPresent(wasPresent:)`). It stays through a silence, like the reading, and
    /// is false before any sound.
    public private(set) var bassPresent = false

    public init() {}

    /// - Returns: true when `sound` or `bassPresent` changed.
    public mutating func take(_ next: SoundReading) -> Bool {
        let bass = next.silent ? bassPresent : next.bassPresent(wasPresent: bassPresent)
        guard bass != bassPresent || next.silent != sound.silent || abs(next.level - sound.level) >= Self.step
        else { return false }
        sound = next
        bassPresent = bass
        return true
    }
}

/// What the Auto control says next to its name.
public enum AutoScenesStatus: Equatable, Sendable {
    /// Auto is off: the user picks the scenes.
    case off
    /// On, but the beat source is not Listen: there is no music to follow.
    case needsListen
    /// On with Listen, but no sound: the scene stays as it is.
    case waiting
    /// On and following the music at this level.
    case following(AutoLevel)

    /// - Parameters:
    ///   - listening: the beat source is Listen.
    ///   - hearing: Listen hears sound (a locked beat is not needed).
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
