import Foundation

// Variants of the EDM bank's Breakdown, Build and Drop: five of each, to be tried on the pad and
// kept or thrown away. Putting one on a pad saves it as that pad's scene, like an edit made in the
// scene editor; "Restore original preset" brings the factory scene back.
//
// What they share:
// - they read right on any beat (`SceneProgram.anyBeat`): every pattern repeats within a few beats,
//   nothing counts from a bar or from the press, and a Drop starts at once. A bar counted from the
//   wrong beat changes nothing that can be seen;
// - more colours than a palette of three: the palette is red, green and blue, and every voice is
//   three tracks with the same timing, one per primary, whose step levels are the parts of the
//   colour of that step. The strongest value per channel wins, so a step can be any colour;
// - never dark: a hit's tail is still up when the next hit lands (Build 30 %, Drop 35 %), and the
//   Breakdown's swells cross each other, so some light is always on (20 % or more);
// - nothing follows Energy: the colours are fixed, and so are the levels;
// - no white.

/// The trial scenes of the EDM bank: `EDMVariants.variants(for:)`.
public enum EDMVariants {
    /// How many variants each of Breakdown, Build and Drop has.
    public static let count = 5

    /// The pads that have variants: Breakdown, Build and Drop.
    public static let pads: [SceneID] = [.ambra, .aurora, .respiro]

    /// The variants of the pad `slot` of the EDM bank, in the order the menu lists them; empty for
    /// a pad without any (Drop 2, and the slots the bank does not show).
    public static func variants(for slot: SceneID) -> [CustomScene] {
        switch slot {
        case .ambra: return breakdowns
        case .aurora: return builds
        case .respiro: return drops
        default: return []
        }
    }

    /// Every variant, Breakdown first.
    public static let all: [CustomScene] = breakdowns + builds + drops

    /// The variant with this id, if it is one.
    public static func scene(id: UUID) -> CustomScene? { all.first { $0.id == id } }

    // MARK: - The picker under a pad

    /// What a pad can play, as the picker under it offers it.
    public enum Look: Hashable, Sendable {
        /// The factory scene.
        case original
        /// The scene the user saved for the pad in the editor. Offered only while there is one: it
        /// says what plays, and choosing it changes nothing.
        case own
        /// One of the pad's ready-made variants, by id.
        case variant(UUID)
    }

    /// What the picker lists for a pad, in order: the original, the user's own edit when the pad
    /// holds one, then the variants.
    /// - Parameter saved: the id of the scene saved for the pad, if any.
    public static func looks(_ variants: [CustomScene], saved: UUID?) -> [Look] {
        let own: [Look] = current(variants, saved: saved) == .own ? [.own] : []
        return [.original] + own + variants.map { .variant($0.id) }
    }

    /// What the pad plays now: a variant when the saved scene is one, the user's own edit when it is
    /// something else, the original when nothing is saved.
    public static func current(_ variants: [CustomScene], saved: UUID?) -> Look {
        guard let saved else { return .original }
        return variants.contains { $0.id == saved } ? .variant(saved) : .own
    }

    // MARK: - Colours

    typealias RGB = (r: Double, g: Double, b: Double)

    static let red: RGB = (1, 0, 0)
    static let orange: RGB = (1, 0.35, 0)
    static let amber: RGB = (1, 0.6, 0)
    static let yellow: RGB = (1, 0.9, 0)
    static let lime: RGB = (0.5, 1, 0)
    static let green: RGB = (0, 1, 0.1)
    static let mint: RGB = (0, 1, 0.5)
    static let teal: RGB = (0, 0.85, 0.7)
    static let cyan: RGB = (0, 0.9, 1)
    static let sky: RGB = (0, 0.5, 1)
    static let blue: RGB = (0, 0.1, 1)
    static let indigo: RGB = (0.3, 0, 1)
    static let violet: RGB = (0.6, 0, 1)
    static let magenta: RGB = (1, 0, 0.8)
    static let pink: RGB = (1, 0.1, 0.45)

    // MARK: - Breakdown

    /// A slow drift from colour to colour with no hits. Two voices take turns: one swells while the
    /// other falls, and the two slopes add up to a steady level, so the colour changes without the
    /// light dipping. The second voice is lower than the first, which is the breath.
    static let breakdowns: [CustomScene] = [
        breakdown(1, "Ocean", every: 4, [blue, cyan, indigo, teal]),
        breakdown(2, "Sunset", every: 4, [magenta, orange, pink, amber]),
        breakdown(3, "Aurora", every: 4, [green, cyan, violet, mint]),
        breakdown(4, "Candy", every: 2, [pink, sky, violet, mint, magenta, cyan, indigo, teal]),
        breakdown(5, "Spectrum", every: 2, [red, amber, lime, mint, cyan, blue, violet, magenta]),
    ]

    /// - Parameters:
    ///   - every: beats from one colour to the next (4: four colours in 16 beats; 2: eight).
    ///   - colours: one per swell, the two voices taking them in turn.
    private static func breakdown(_ number: Int, _ name: String, every: Int, _ colours: [RGB]) -> CustomScene {
        let beats = 16
        var first = [RGB?](repeating: nil, count: beats), second = first
        for (index, colour) in colours.enumerated() where index * every < beats {
            if index % 2 == 0 { first[index * every] = colour } else { second[index * every] = colour }
        }
        // Up over `every` beats to the step, down over `every` beats after it: where one voice is at
        // its top the other is at nothing, and in between the two slopes are each other's mirror.
        let span = Double(every)
        let swell = { (name: String, steps: [RGB?], peak: Double) in
            voice(
                name, sound: .free, stepsPerBeat: 1, lengthBeats: beats, steps, attack: span, hold: 0, release: span, peak: peak,
                blend: .add)
        }
        return scene(.ambra, number, "Breakdown · \(name)", swell("Swell", first, 0.45) + swell("Answer", second, 0.32))
    }

    // MARK: - Build

    /// Tension without a count: pulses on every beat (or faster), in colours that keep changing, with
    /// a tail that is still at 30 % when the next pulse lands.
    static let builds: [CustomScene] = [
        // A ladder of eight colours, cool to hot, one rung a beat: it climbs again every eight beats.
        build(1, "Ladder", pulses(perBeat: 1, [blue, sky, cyan, mint, lime, yellow, orange, red])),
        // Hot colours on the beat with a softer pulse of the same colour between two beats.
        build(2, "Heat", pulses(perBeat: 2, [yellow, yellow, orange, orange, red, red, magenta, magenta], levels: [1, 0.75])),
        // Eighths that swap between two colours: the busiest of the five.
        build(3, "Runner", pulses(perBeat: 2, [cyan, magenta, cyan, magenta, sky, pink, sky, pink], levels: [0.95, 0.95])),
        // Each beat swells up into itself and lets go: a pull instead of a hit.
        build(
            4, "Pull",
            voice(
                "Pull", sound: .kick, stepsPerBeat: 1, lengthBeats: 8,
                [violet, indigo, blue, sky, cyan, mint, lime, yellow].map(Optional.some),
                attack: 0.85, hold: 0.04, release: 0.7, peak: 1)),
        // Two colours trade places on the beat, each answered by a short echo.
        build(5, "Sirens", pulses(perBeat: 2, [amber, amber, violet, violet, pink, pink, cyan, cyan], levels: [1, 0.7])),
    ]

    private static func build(_ number: Int, _ name: String, _ tracks: [ProgramTrack]) -> CustomScene {
        scene(.aurora, number, "Build · \(name)", tracks)
    }

    // MARK: - Drop

    /// Full hits in colours that keep changing, down to 35 % and never lower before the next one.
    static let drops: [CustomScene] = [
        // Every beat a full hit in the next colour of the wheel.
        drop(1, "Rainbow", hits(perBeat: 1, [red, orange, yellow, green, cyan, blue, violet, magenta])),
        // Fire into ultraviolet and back, a colour a beat.
        drop(2, "Inferno", hits(perBeat: 1, [red, magenta, violet, blue, violet, magenta, red, orange])),
        // Eighths: a full hit on the beat and a strong one between, acid green against magenta.
        drop(3, "Acid", hits(perBeat: 2, [green, magenta, lime, pink, green, magenta, mint, violet], levels: [1, 0.85])),
        // No gaps at all: the light stays near full and the colour changes twice a beat.
        drop(
            4, "Storm",
            voice(
                "Storm", sound: .kick, stepsPerBeat: 2, lengthBeats: 4,
                // Round the wheel in order: two neighbours that overlap make a colour between them,
                // where two opposite ones would make white.
                [red, amber, yellow, green, cyan, blue, violet, magenta].map(Optional.some),
                attack: 0.06, hold: 0.3, release: 0.6, peak: 1)),
        // A heavy hit every two beats with a long tail, and a softer answer of its colour in between.
        drop(
            5, "Half-time",
            voice(
                "Weight", sound: .kick, stepsPerBeat: 1, lengthBeats: 8,
                [red, nil, amber, nil, cyan, nil, violet, nil], attack: 0.05, hold: 0.2, release: 3.0, peak: 1)
                + voice(
                    "Answer", sound: .clap, stepsPerBeat: 1, lengthBeats: 8,
                    [nil, red, nil, amber, nil, cyan, nil, violet], attack: 0.05, hold: 0.08, release: 0.9, peak: 0.6)),
    ]

    private static func drop(_ number: Int, _ name: String, _ tracks: [ProgramTrack]) -> CustomScene {
        scene(.respiro, number, "Drop · \(name)", tracks)
    }

    // MARK: - Vocabulary

    /// The level a hit has come down to when the next one lands, for Build and for Drop.
    static let buildTail = 0.30
    static let dropTail = 0.35

    /// One pulse per step, each in its colour, down to `buildTail` before the next.
    private static func pulses(perBeat: Int, _ colours: [RGB], levels: [Double] = [1]) -> [ProgramTrack] {
        steady("Pulse", perBeat: perBeat, colours, levels: levels, tail: buildTail, hold: 0.06)
    }

    /// One hit per step, each in its colour, down to `dropTail` before the next.
    private static func hits(perBeat: Int, _ colours: [RGB], levels: [Double] = [1]) -> [ProgramTrack] {
        steady("Hit", perBeat: perBeat, colours, levels: levels, tail: dropTail, hold: 0.1)
    }

    /// A step on every position, `levels` taken in turn (a full step and softer ones between), with
    /// the release that leaves `tail` standing one step after the softest of them.
    private static func steady(
        _ name: String, perBeat: Int, _ colours: [RGB], levels: [Double], tail: Double, hold: Double
    ) -> [ProgramTrack] {
        let step = 1 / Double(perBeat)
        let held = min(hold, step / 4)
        let steps: [RGB?] = colours.enumerated().map { index, colour in
            let level = levels[index % levels.count]
            return (colour.r * level, colour.g * level, colour.b * level)
        }
        return voice(
            name, sound: .kick, stepsPerBeat: perBeat, lengthBeats: colours.count / perBeat, steps,
            attack: 0.05, hold: held, release: release(leaving: tail / (levels.min() ?? 1), after: step - held), peak: 1)
    }

    /// The release (beats) after which an envelope that started falling `gap` beats ago is at `level`
    /// of its top. The fall is the smoothstep of `CompiledProgram.envelope`.
    static func release(leaving level: Double, after gap: Double) -> Double {
        // Solve 1 − s(y) = level for y in 0…1, s(y) = y²(3 − 2y).
        var low = 0.0, high = 1.0
        for _ in 0..<40 {
            let y = (low + high) / 2
            if 1 - y * y * (3 - 2 * y) > level { low = y } else { high = y }
        }
        return min(ProgramTrack.maxRelease, gap / max(0.05, (low + high) / 2))
    }

    /// One voice: three tracks with the same timing, one per primary. A step's colour is split into
    /// its red, green and blue parts, each the level of that step in its track; nil is no step.
    /// The tracks never follow Energy, or the parts of a colour would drift apart.
    static func voice(
        _ name: String, sound: TrackSound, stepsPerBeat: Int, lengthBeats: Int, _ steps: [RGB?], attack: Double, hold: Double,
        release: Double, peak: Double, blend: TrackBlend = .max
    ) -> [ProgramTrack] {
        let parts: [(String, TrackColor, (RGB) -> Double)] = [
            ("R", .first, { $0.r }), ("G", .second, { $0.g }), ("B", .third, { $0.b }),
        ]
        return parts.compactMap { suffix, colour, part in
            let levels = steps.map { step in step.map { min(1, max(0, part($0))) } ?? 0 }
            // A primary that no step uses needs no track.
            guard levels.contains(where: { $0 > 0 }) else { return nil }
            return ProgramTrack(
                name: "\(name) \(suffix)", sound: sound, stepsPerBeat: stepsPerBeat, lengthBeats: lengthBeats, steps: levels,
                target: .all, attack: attack, hold: hold, release: release, peak: peak, color: colour, blend: blend,
                softFollowsEnergy: false)
        }
    }

    /// A variant of the pad `slot`: red, green and blue as its palette, tracks only, on any beat.
    private static func scene(_ slot: SceneID, _ number: Int, _ name: String, _ tracks: [ProgramTrack]) -> CustomScene {
        let pad = (SceneID.allCases.firstIndex(of: slot) ?? 0) + 1
        var program = SceneProgram(baseLevel: 0, tracks: tracks, anyBeat: true)
        for index in program.tracks.indices {
            program.tracks[index].id = UUID(uuidString: String(format: "13013800-0000-4000-a%01d%02d-%012d", pad, number, index + 1))!
        }
        return CustomScene(
            id: UUID(uuidString: String(format: "13013800-0000-4000-9%03d-%012d", pad, number))!,
            name: name, presetSlot: slot, presetBank: .club, base: slot,
            colors: [SceneRGB(r: 1, g: 0, b: 0), SceneRGB(r: 0, g: 1, b: 0), SceneRGB(r: 0, g: 0, b: 1)],
            energy: 0.7, subdivision: .one, warmth: 1, leftLevel: 1, centerLevel: 1, rightLevel: 1, program: program
        ).sanitized
    }
}
