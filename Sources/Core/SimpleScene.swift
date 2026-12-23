import Foundation

// The simple scene: what the one-screen scene editor edits. One track that reaches every light, a bar
// of sixteen steps and one feel. A scene with more than that (several tracks, a track changed in the
// full editor, a House choreography) is not a simple scene and opens in the full editor ("Advanced").

/// A ready-made rhythm of a simple scene: which of the bar's sixteen steps are hits.
public enum SceneRhythm: String, CaseIterable, Identifiable, Sendable {
    case everyBeat, halfTime, offbeats, eighths, threeThreeTwo, everyBar
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .everyBeat: return String(localized: "Every beat")
        case .halfTime: return String(localized: "Half-time")
        case .offbeats: return String(localized: "Offbeats")
        case .eighths: return String(localized: "Eighths")
        case .threeThreeTwo: return "3 + 3 + 2"
        case .everyBar: return String(localized: "Once a bar")
        }
    }

    public var hint: String {
        switch self {
        case .everyBeat: return String(localized: "Beats 1, 2, 3 and 4")
        case .halfTime: return String(localized: "Beats 1 and 3")
        case .offbeats: return String(localized: "Between the beats")
        case .eighths: return String(localized: "Twice a beat")
        case .threeThreeTwo: return String(localized: "Long, long, short")
        case .everyBar: return String(localized: "Beat 1 only")
        }
    }

    /// The steps that are hits, counted in sixteenths from the start of the bar.
    var hits: [Int] {
        switch self {
        case .everyBeat: return [0, 4, 8, 12]
        case .halfTime: return [0, 8]
        case .offbeats: return [2, 6, 10, 14]
        case .eighths: return [0, 2, 4, 6, 8, 10, 12, 14]
        case .threeThreeTwo: return [0, 6, 12]
        case .everyBar: return [0]
        }
    }

    /// The bar's sixteen steps: 1 on a hit, 0 elsewhere.
    public var steps: [Double] { (0..<SimpleScene.stepCount).map { hits.contains($0) ? 1 : 0 } }
}

/// How each hit of a simple scene looks.
public enum SceneFeel: String, CaseIterable, Identifiable, Sendable {
    case punch, pulse, swell, steady
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .punch: return String(localized: "Punch")
        case .pulse: return String(localized: "Pulse")
        case .swell: return String(localized: "Swell")
        case .steady: return String(localized: "Steady")
        }
    }

    public var hint: String {
        switch self {
        case .punch: return String(localized: "A sharp hit that drops back fast")
        case .pulse: return String(localized: "A softer hit with a longer tail")
        case .swell: return String(localized: "Rises into each hit and falls away")
        case .steady: return String(localized: "Stays on and changes color on each hit")
        }
    }

    /// Attack, hold and release in beats, and the level between hits.
    struct Shape: Equatable, Sendable {
        var attack: Double
        var hold: Double
        var release: Double
        var floor: Double
    }

    /// The level a full hit has come down to when the next one lands. On a real LED rope anything near
    /// 15 % reads as off, and dark, light, dark, light is flashing (see `ClubSceneBank`).
    static let punchTail = 0.35
    static let pulseTail = 0.45
    /// The level a Swell rests on between two hits.
    static let swellFloor = 0.2

    /// The feel's envelope for a rhythm whose hits are at most `gap` beats apart and whose softest hit
    /// has `softest` of a full one.
    ///
    /// - Punch and Pulse are never dark between two hits: the tail of one hit is still up when the next
    ///   lands, by the rule of the EDM variants (`EDMVariants.release`). After the softest hit it is at
    ///   the feel's tail level, so after a full hit it is higher (at most 80 %).
    /// - Swell rises over half the gap and falls over the other half, above a floor of 20 %.
    /// - Steady holds each hit until the next one, on a floor of 100 %: the level never moves and only
    ///   the color changes.
    func shape(gap: Double, softest: Double) -> Shape {
        let g = gap.isFinite ? min(Double(SimpleScene.lengthBeats), max(0.25, gap)) : Double(SimpleScene.lengthBeats)
        let soft = softest.isFinite ? min(1, max(0.25, softest)) : 1
        switch self {
        case .punch:
            let hold = min(0.1, g / 4)
            return Shape(
                attack: 0.04, hold: hold,
                release: EDMVariants.release(leaving: min(0.8, Self.punchTail / soft), after: g - hold), floor: 0)
        case .pulse:
            return Shape(
                attack: min(0.25, g / 3), hold: 0,
                release: EDMVariants.release(leaving: min(0.8, Self.pulseTail / soft), after: g), floor: 0)
        case .swell:
            return Shape(attack: g / 2, hold: 0, release: g / 2, floor: Self.swellFloor)
        case .steady:
            return Shape(attack: 0.05, hold: g, release: 0.05, floor: 1)
        }
    }
}

/// A scene as the simple editor shows it: the bar's sixteen steps and the feel. The scene's three
/// colors, its name and everything else stay in the `CustomScene`.
public struct SimpleScene: Equatable, Sendable {
    /// One bar of sixteenths.
    public static let stepsPerBeat = 4
    public static let lengthBeats = 4
    public static let stepCount = stepsPerBeat * lengthBeats

    /// Level of each step: 0 off, 1 a full hit, in between a softer hit. Always `stepCount` long.
    public private(set) var steps: [Double]
    public var feel: SceneFeel

    public init(steps: [Double], feel: SceneFeel) {
        self.steps = (0..<Self.stepCount).map { i in
            i < steps.count && steps[i].isFinite ? min(1, max(0, steps[i])) : 0
        }
        self.feel = feel
    }

    /// Every beat with a punch: what a new scene starts as.
    public init(rhythm: SceneRhythm = .everyBeat, feel: SceneFeel = .punch) {
        self.init(steps: rhythm.steps, feel: feel)
    }

    /// The ready-made rhythm the steps are, if any.
    public var rhythm: SceneRhythm? { SceneRhythm.allCases.first { $0.steps == steps } }

    public mutating func setSteps(_ steps: [Double]) { self = SimpleScene(steps: steps, feel: feel) }

    /// A click on a step: full hit, softer hit, off (`StepPaint.next`). Nothing for a step out of range.
    public mutating func cycleStep(_ index: Int) {
        guard steps.indices.contains(index) else { return }
        steps[index] = StepPaint.next(after: steps[index])
    }

    /// The longest wait between two hits in beats, around the bar; the whole bar with one hit or none.
    public var gap: Double {
        let hits = steps.indices.filter { steps[$0] > 0 }
        guard hits.count > 1 else { return Double(Self.lengthBeats) }
        var longest = 0
        for (index, hit) in hits.enumerated() {
            let next = index + 1 < hits.count ? hits[index + 1] : hits[0] + Self.stepCount
            longest = max(longest, next - hit)
        }
        return Double(longest) / Double(Self.stepsPerBeat)
    }

    /// The level of the softest hit; 1 without hits.
    var softest: Double { steps.filter { $0 > 0 }.min() ?? 1 }

    /// The scene's one track: every light, the three colors in turn, the feel's envelope for this rhythm.
    public func track(id: UUID) -> ProgramTrack {
        let shape = feel.shape(gap: gap, softest: softest)
        return ProgramTrack(
            id: id, name: String(localized: "Main"), sound: .free, stepsPerBeat: Self.stepsPerBeat,
            lengthBeats: Self.lengthBeats, steps: steps, target: .all, motion: .together, direction: .forward,
            spread: 0, attack: shape.attack, hold: shape.hold, release: shape.release, floor: shape.floor, peak: 1,
            color: .cycle, blend: .max, softFollowsEnergy: false
        ).sanitized
    }

    /// The scene's program: the one track alone, read right on any beat.
    public func program(trackID: UUID) -> SceneProgram {
        SceneProgram(baseLevel: 0, tracks: [track(id: trackID)], anyBeat: true).sanitized
    }

    /// The simple scene `scene` is; nil for anything else: no tracks, several tracks, another grid, or a
    /// track whose settings were changed in the full editor. The track's name and label do not count.
    public init?(_ scene: CustomScene) {
        guard let program = scene.program?.sanitized, program.tracks.count == 1, let track = program.tracks.first,
            track.stepsPerBeat == Self.stepsPerBeat, track.lengthBeats == Self.lengthBeats
        else { return nil }
        for feel in SceneFeel.allCases {
            let candidate = SimpleScene(steps: track.steps, feel: feel)
            var expected = candidate.program(trackID: track.id)
            expected.tracks[0].name = track.name
            expected.tracks[0].sound = track.sound
            if expected == program {
                self = candidate
                return
            }
        }
        return nil
    }
}

extension CustomScene {
    /// The scene as the simple editor shows it; nil when it is not a simple scene (`SimpleScene.init(_:)`).
    public var simple: SimpleScene? { SimpleScene(self) }

    /// A new scene as the simple editor starts it: every beat, a punch, the default colors.
    public static var simpleStart: CustomScene {
        var scene = CustomScene()
        scene.setSimple(SimpleScene())
        return scene
    }

    /// Makes the scene the simple scene `simple`: its tracks, and the House choreography under them, are
    /// replaced by the one track. A scene that already was simple keeps its track's id, name and label.
    /// Colors, name, energy, speed and levels stay.
    public mutating func setSimple(_ simple: SimpleScene) {
        let old = self.simple == nil ? nil : program?.tracks.first
        var next = simple.program(trackID: old?.id ?? UUID())
        if let old {
            next.tracks[0].name = old.name
            next.tracks[0].sound = old.sound
        }
        program = next
    }

    /// Plays `rhythm`. A scene that is not simple becomes one, with a punch.
    public mutating func setRhythm(_ rhythm: SceneRhythm) {
        var next = simple ?? SimpleScene()
        next.setSteps(rhythm.steps)
        setSimple(next)
    }

    /// Plays with `feel`. A scene that is not simple becomes one, on every beat.
    public mutating func setFeel(_ feel: SceneFeel) {
        var next = simple ?? SimpleScene()
        next.feel = feel
        setSimple(next)
    }

    /// One line that says how the scene plays, for its card: the rhythm and the feel of a simple scene
    /// ("Every beat · Punch"), the number of tracks of one built in the full editor, or the House
    /// movement of one without tracks.
    public var summary: String {
        if let simple {
            return "\(simple.rhythm?.title ?? String(localized: "Own rhythm")) · \(simple.feel.title)"
        }
        guard let program else { return base.title }
        let count = program.tracks.count
        return count == 1 ? String(localized: "1 track") : String(localized: "\(String(describing: count)) tracks")
    }

    /// A click on a step of the simple editor's bar. Nothing for a scene that is not simple.
    public mutating func cycleSimpleStep(_ index: Int) {
        guard var next = simple else { return }
        next.cycleStep(index)
        setSimple(next)
    }
}
