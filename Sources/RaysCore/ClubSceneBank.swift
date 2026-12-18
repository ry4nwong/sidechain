import Foundation

// "EDM" bank (id `club`): four factory scenes for bass music around 140–150 BPM, where the drums
// play half-time (kick on 1, snare on 3). Breakdown, Build and Drop are the three states a track of
// that kind moves through; Auto holds each one for anything from a few seconds to a minute. Drop 2 is
// a second drop for the laser: the lights stay very low under it.
// Every scene is a track-only `SceneProgram` (`baseLevel` 0), so it is fully editable in the scene editor.
//
// Shared rules:
// - every scene is a loop that reads right from any beat: nothing counts from the press;
// - the main tracks reach every light, so a rig of one light that shows a single colour (the rope)
//   gets the whole scene; on a rig of bars the same hits bloom from the centre, travel or alternate;
// - different colours do not sit on a light at full together (the "strongest" blend would wash them out);
// - warm white only on the Drop's impact: no static white, no fast white strobe;
// - strong steps are 1 (always full); the Drop's ghost steps are 0.5 and follow Energy; the Build's
//   ramp steps are fixed levels, so the rise is the same at any Energy; Drop 2's nudges are soft
//   steps that follow Energy up to a ceiling of 12 %.

/// The factory scenes of the EDM bank: one per pad the bank shows (`SceneBank.pads(origin:)`).
public enum ClubSceneBank {
    /// Built once: stable scene and track ids, identical on every lookup and every launch.
    public static let scenes: [CustomScene] = SceneBank.pads(origin: .club).map(make)

    /// The scene of the pad that plays for `slot` (`SceneBank.pad(for:origin:)`): every slot answers.
    public static func scene(for slot: SceneID) -> CustomScene {
        let pad = SceneBank.pad(for: slot, origin: .club)
        return scenes.first { $0.presetSlot == pad } ?? scenes[0]
    }

    public static func scene(id: UUID) -> CustomScene? { scenes.first { $0.id == id } }

    /// Short card line, the EDM counterpart of `SceneID.subtitle`.
    public static func subtitle(for slot: SceneID) -> String {
        switch SceneBank.pad(for: slot, origin: .club) {
        case .aurora: return String(localized: "Rise · 16-beat loop")
        case .respiro: return String(localized: "Half-time · 1 and 3")
        case .chase: return String(localized: "Laser · lights low")
        default: return String(localized: "Glow · slow breath")
        }
    }

    // MARK: - Factory

    private static func make(_ slot: SceneID) -> CustomScene {
        // Ids follow the slot's place among the six, so Build and Drop keep the ids they always had,
        // and Drop 2 has the id slot 4 had.
        let number = (SceneID.allCases.firstIndex(of: slot) ?? 0) + 1
        let (name, colors, tracks) = design(slot)
        let ids = tracks.indices.map { trackID(scene: number, track: $0 + 1) }
        let program = SceneProgram(
            baseLevel: 0,
            tracks: zip(ids, tracks).map { id, track in
                var t = track
                t.id = id
                return t
            })
        return CustomScene(
            id: sceneID(number), name: name, presetSlot: slot, presetBank: .club, base: slot,
            colors: colors, energy: 0.7, subdivision: .one, warmth: 1,
            leftLevel: 1, centerLevel: 1, rightLevel: 1, program: program
        ).sanitized
    }

    static func sceneID(_ number: Int) -> UUID {
        UUID(uuidString: String(format: "13013800-0000-4000-8000-%012d", number))!
    }

    static func trackID(scene: Int, track: Int) -> UUID {
        UUID(uuidString: String(format: "13013800-0000-4000-8%03d-%012d", scene, track))!
    }

    private static func design(_ slot: SceneID) -> (String, [SceneRGB], [ProgramTrack]) {
        switch slot {
        case .aurora: return build
        case .respiro: return drop
        case .chase: return dropTwo
        default: return breakdown
        }
    }

    /// Breakdown: a gradual glow with no hits and no white. Two long swells take turns, eight beats
    /// apart, and add up where they overlap, so the level breathes in a smooth curve between about a
    /// quarter and 60 % and never rests. Both swells take the next colour every 16 beats, each while it
    /// is dark, so one colour fades into the next over a few beats and the three come round after 48.
    /// On a rig of bars the swell travels left → right.
    private static var breakdown: (String, [SceneRGB], [ProgramTrack]) {
        // All three are brightest in blue, so the level does not sag while one fades into the next.
        let violet = rgb(0.5, 0, 1), azure = rgb(0, 0.38, 1), cyan = rgb(0, 0.95, 1)
        let swell = { (name: String, beat: Int) in
            // Rises over 4 beats to its step, stays 1, falls over 6: dark for 5 beats before its next
            // rise, which is where `.cycle` changes its colour unseen. The two swells overlap only on
            // their slopes, so their sum dips to about 0.42 of the peak and never passes it.
            ProgramTrack(
                name: name, sound: .free, stepsPerBeat: 1, lengthBeats: 16, steps: grid(16, [beat]),
                target: .all, direction: .forward, spread: 0.5,
                attack: 4, hold: 1, release: 6, peak: 0.6, color: .cycle, blend: .add)
        }
        return ("Breakdown", [violet, azure, cyan], [swell("Swell", 4), swell("Swell answer", 12)])
    }

    /// Build: a 16-beat loop that keeps rising, on the beat grid. A pulse on every beat, each one higher
    /// than the last and climbing cyan → magenta → gold; under the last two bars a gold lift raises the
    /// level the pulses fall back to, and the last bar rolls in eighths up to full. Then the loop starts
    /// again from low. On a rig of bars the pulses bloom from the centre and the roll alternates left and
    /// right. No white: that is kept for the drop.
    private static var build: (String, [SceneRGB], [ProgramTrack]) {
        let cyan = rgb(0, 0.72, 1), magenta = rgb(1, 0.08, 0.62), gold = rgb(1, 0.72, 0.2)
        let pulse = { (name: String, steps: [Double], color: TrackColor) in
            ProgramTrack(
                name: name, sound: .kick, stepsPerBeat: 1, lengthBeats: 16, steps: steps,
                target: .all, direction: .center, spread: 0.05,
                attack: 0.04, hold: 0.08, release: 0.85, color: color, softFollowsEnergy: false)
        }
        return (
            "Build", [cyan, magenta, gold],
            [
                ProgramTrack(
                    name: "Floor", sound: .free, stepsPerBeat: 1, lengthBeats: 4, steps: grid(4, []),
                    target: .all, floor: 0.16, color: .first),
                pulse("Rise 1", ramp(16, from: 0, [0.38, 0.41, 0.44, 0.47, 0.50, 0.53, 0.56, 0.59]), .first),
                pulse("Rise 2", ramp(16, from: 8, [0.64, 0.69, 0.74, 0.80]), .second),
                ProgramTrack(
                    name: "Roll", sound: .hat, stepsPerBeat: 2, lengthBeats: 16,
                    steps: ramp(32, from: 24, [0.84, 0.86, 0.88, 0.90, 0.93, 0.96, 1, 1]),
                    target: .all, motion: .alternate,
                    attack: 0.04, hold: 0.06, release: 0.6, color: .third, softFollowsEnergy: false),
                // Rises through bar 3, holds under the roll and lets go just before the loop starts again.
                ProgramTrack(
                    name: "Lift", sound: .free, stepsPerBeat: 1, lengthBeats: 16, steps: grid(16, [14]),
                    target: .all, attack: 4, hold: 1.8, release: 0.25, peak: 0.55, color: .third),
            ]
        )
    }

    /// Drop: half-time weight, counted from the anchored downbeat. Dark until it, then a gold impact on
    /// every light with the centre whites, which comes back every 16 beats. Under it, full hits on beats
    /// 1 and 3 and ghost hits on 2 and 4 (they follow Energy), crimson in one bar and violet in the next;
    /// every hit is back down before the next beat, over a violet floor that keeps every light on. On a
    /// rig of bars each hit blooms from the centre to the sides.
    private static var drop: (String, [SceneRGB], [ProgramTrack]) {
        let crimson = rgb(1, 0.04, 0.1), violet = rgb(0.6, 0, 1), gold = rgb(1, 0.7, 0.32)
        let bar = [1, 0.5, 1, 0.5], rest = [0.0, 0, 0, 0]
        let hits = { (name: String, steps: [Double], color: TrackColor) in
            ProgramTrack(
                name: name, sound: .kick, stepsPerBeat: 1, lengthBeats: 8, steps: steps,
                target: .all, direction: .center, spread: 0.04,
                attack: 0.04, hold: 0.12, release: 0.8, color: color)
        }
        return (
            "Drop", [crimson, violet, gold],
            [
                ProgramTrack(
                    name: "Impact", sound: .accent, stepsPerBeat: 1, lengthBeats: 16, steps: grid(16, [0]),
                    target: .all, attack: 0.04, hold: 0.25, release: 2, color: .third),
                ProgramTrack(
                    name: "Impact white", sound: .accent, stepsPerBeat: 1, lengthBeats: 16, steps: grid(16, [0]),
                    target: centerCOB([0, 1, 2]), attack: 0.04, hold: 0.12, release: 0.9),
                ProgramTrack(
                    name: "Floor", sound: .free, stepsPerBeat: 1, lengthBeats: 4, steps: grid(4, []),
                    target: .all, floor: 0.12, color: .second),
                hits("Bars 1 and 3", bar + rest, .first),
                hits("Bars 2 and 4", rest + bar, .second),
            ]
        )
    }

    /// Drop 2: the laser is the show and the lights only keep the room from going black. Every light
    /// rests on a glow of 4 % that never goes out, and is nudged on beats 1 and 3: up over half a beat,
    /// down over a beat and a bit, so nothing hits. The nudge follows Energy: about 10 % at the factory
    /// Energy, just under 12 % at full, gone at zero. One deep colour for 8 beats, fading into the next
    /// over the phrase's last two; the three come round after 24. No white.
    /// On a rig of bars the whole picture travels left → right, half a beat from one light to the next:
    /// the nudge is a slow dim wave across the stage instead of a hit in place.
    private static var dropTwo: (String, [SceneRGB], [ProgramTrack]) {
        // All three are brightest in blue, so the glow keeps its level while one fades into the next.
        let blue = rgb(0, 0.12, 1), violet = rgb(0.4, 0, 1), magenta = rgb(0.9, 0, 1)
        let travel = 0.5
        let glow = { (name: String, beat: Int) in
            // Rises over 2 beats to its step, stays 2, falls over 2: the two glows take turns and their
            // slopes add up to the same 4 % at every moment. Each has one step in 8 beats, so `.cycle`
            // gives it the next colour every 8 beats, and the second glow hands over to the first one's
            // next colour.
            ProgramTrack(
                name: name, sound: .free, stepsPerBeat: 1, lengthBeats: 8, steps: grid(8, [beat]),
                target: .all, direction: .forward, spread: travel,
                attack: 2, hold: 2, release: 2, peak: 0.04, color: .cycle, blend: .add)
        }
        let nudge = { (name: String, beat: Int) in
            // One step in 8 beats, like the glows, so it takes the colour of its phrase. A soft step:
            // 0.078 of full at Energy 1, on top of the glow.
            ProgramTrack(
                name: name, sound: .kick, stepsPerBeat: 1, lengthBeats: 8,
                steps: (0..<8).map { $0 == beat ? 0.78 : 0 },
                target: .all, direction: .forward, spread: travel,
                attack: 0.5, hold: 0.1, release: 1.3, peak: 0.1, color: .cycle, blend: .add)
        }
        return (
            "Drop 2", [blue, violet, magenta],
            [
                glow("Glow", 0), glow("Glow answer", 4),
                nudge("Nudge beat 1", 0), nudge("Nudge beat 3", 2), nudge("Nudge beat 5", 4), nudge("Nudge beat 7", 6),
            ]
        )
    }

    // MARK: - Vocabulary

    private static func centerCOB(_ cobs: [Int]) -> TrackTarget {
        TrackTarget(left: false, right: false, color: false, warm: true, cobs: mask(cobs, RigFrame.centerCOBs))
    }

    private static func mask(_ on: [Int], _ count: Int) -> [Bool] { (0..<count).map(on.contains) }

    /// Strong steps: 1 (always full) on the steps in `strong`, the others off.
    private static func grid(_ count: Int, _ strong: [Int]) -> [Double] {
        (0..<count).map { strong.contains($0) ? 1 : 0 }
    }

    /// `levels` on successive steps from `start`, the other steps off.
    private static func ramp(_ count: Int, from start: Int, _ levels: [Double]) -> [Double] {
        (0..<count).map { levels.indices.contains($0 - start) ? levels[$0 - start] : 0 }
    }

    private static func rgb(_ r: Double, _ g: Double, _ b: Double) -> SceneRGB { SceneRGB(r: r, g: g, b: b) }
}
