import XCTest
@testable import RaysOutput
@testable import RaysTempo
@testable import RaysCore
@testable import RaysEngine

/// EDM bank (id `club`): identity of its four factory scenes and their real rendering, on the rope
/// (one light that shows a single colour) and on the classic rig of bars (SceneLook, sequencer gesture,
/// 30 Hz engine). No UI, no hardware.
///
/// The rope traces these tests judge are printed by
/// `RAYS_PRINT_EDM_TRACE=1 swift test --filter ClubSceneBankTests/testPrintTheRopeTraces`.
final class ClubSceneBankTests: XCTestCase {
    static let pads: [SceneID] = [.ambra, .aurora, .respiro, .chase]
    /// The tempos of the music the bank is written for, and the slower end of the old bank.
    let bpms = [130.0, 140.0, 150.0]
    let looks = Dictionary(uniqueKeysWithValues: pads.map { ($0, SceneLook(ClubSceneBank.scene(for: $0))) })

    /// The library the app runs with: the built-in profiles plus the bundled `Profiles/`.
    static let library: ProfileLibrary = {
        let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Profiles", isDirectory: true)
        return ProfileLibrary(extra: ProfileLibrary.loadProfiles(in: directory).profiles)
    }()
    /// "Rope only": one RGB light in a group of its own.
    static let ropeRig = PatchRig(patch: RopeRig.ropeOnlyPatch(), library: library).spatial
    let ropeLooks = Dictionary(
        uniqueKeysWithValues: pads.map { ($0, SceneLook(ClubSceneBank.scene(for: $0), rig: ropeRig)) })

    /// Pattern and phrase both from `beat` unless given (anchor at 0), Energy as the factory default.
    func frame(_ slot: SceneID, _ beat: Double, phrase: Double? = nil, energy: Double = 0.7) -> RigFrame {
        looks[slot]!.render(slot, SceneContext(beat: beat, phrase: phrase ?? beat, energy: energy, minAttack: 0.06))
    }

    /// The rope's colour at `beat` (its level is the colour's `peak`).
    func rope(_ slot: SceneID, _ beat: Double, energy: Double = 0.7) -> LightColor {
        let f = ropeLooks[slot]!.render(slot, SceneContext(beat: beat, phrase: beat, energy: energy, minAttack: 0.06))
        return f.groups[0].light.rgb[0]
    }

    /// Four steps per beat, as the traces are printed.
    func ropeSteps(_ slot: SceneID, beats: Int, energy: Double) -> [LightColor] {
        (0..<beats * 4).map { rope(slot, Double($0) / 4, energy: energy) }
    }

    /// Hue in turns (0 red, ⅓ green, ⅔ blue).
    func hue(_ c: LightColor) -> Double {
        let hi = max(c.r, c.g, c.b), lo = min(c.r, c.g, c.b)
        guard hi - lo > 1e-9 else { return 0 }
        let d = hi - lo
        let h = hi == c.r ? (c.g - c.b) / d : (hi == c.g ? 2 + (c.b - c.r) / d : 4 + (c.r - c.g) / d)
        return (h / 6 + 1).truncatingRemainder(dividingBy: 1)
    }
    func hueDistance(_ a: LightColor, _ b: LightColor) -> Double {
        let d = abs(hue(a) - hue(b))
        return min(d, 1 - d)
    }

    func seg(_ f: RigFrame, _ i: Int) -> Double { f.center.rgb[i].peak }
    func rgbPeaks(_ f: RigFrame) -> [Double] { ([f.left.rgb[0]] + f.center.rgb + [f.right.rgb[0]]).map(\.peak) }
    func cobs(_ f: RigFrame) -> [Double] { f.left.cob + f.center.cob + f.right.cob }
    func full(_ x: Double, _ msg: String = "", line: UInt = #line) { XCTAssertEqual(x, 1, accuracy: 1e-6, msg, line: line) }
    func bounded(_ f: RigFrame) -> Bool {
        let rgb = [f.left, f.center, f.right].flatMap(\.rgb)
        return rgb.allSatisfy { $0.isFinite && [$0.r, $0.g, $0.b, $0.w].allSatisfy { (0...1).contains($0) } }
            && cobs(f).allSatisfy { $0.isFinite && (0...1).contains($0) }
    }

    // MARK: Identity

    func testTheBankIsCalledEDMAndKeepsItsId() {
        XCTAssertEqual(SceneBankInfo.club.name, "EDM")
        XCTAssertEqual(SceneBankInfo.club.id.rawValue, "club", "saved files name the bank by this id")
        XCTAssertEqual(SceneBankInfo.club.origin, .club)
        XCTAssertEqual(SceneBankInfo.club.pads, Self.pads)
        XCTAssertEqual(SceneBankInfo.builtIn.map(\.name), ["House", "EDM"])
    }

    func testFourStableEditableFactoryScenesOnTheirPads() throws {
        XCTAssertEqual(ClubSceneBank.scenes.map(\.name), ["Breakdown", "Build", "Drop", "Drop 2"])
        XCTAssertEqual(ClubSceneBank.scenes.map(\.presetSlot), Self.pads)
        // Build and Drop keep the ids they always had; Breakdown and Drop 2 take the ones slots 1 and 4 had.
        XCTAssertEqual(
            ClubSceneBank.scenes.map(\.id.uuidString),
            [1, 5, 6, 4].map { "13013800-0000-4000-8000-00000000000\($0)" })
        var trackIDs = Set<UUID>()
        for slot in Self.pads {
            let s = ClubSceneBank.scene(for: slot)
            XCTAssertEqual(s.presetSlot, slot); XCTAssertEqual(s.base, slot); XCTAssertEqual(s.presetBank, .club)
            XCTAssertEqual(s.energy, 0.7); XCTAssertEqual(s.warmth, 1); XCTAssertEqual(s.subdivision, .one)
            XCTAssertEqual([s.leftLevel, s.centerLevel, s.rightLevel], [1, 1, 1])
            XCTAssertEqual(s, s.sanitized, "stored already clean")
            XCTAssertLessThanOrEqual(s.name.count, 12, "fits the 180 px card")
            XCTAssertEqual(ClubSceneBank.scene(id: s.id), s)
            XCTAssertEqual(ClubSceneBank.scene(for: slot), s, "cached: same track ids on every lookup")

            let program = try XCTUnwrap(s.program)
            XCTAssertEqual(program.baseLevel, 0, "only tracks, no hidden house choreography")
            XCTAssertLessThanOrEqual(program.tracks.count, SceneProgram.maxTracks)
            XCTAssertGreaterThanOrEqual(program.tracks.count, 2)
            for t in program.tracks {
                XCTAssertTrue(trackIDs.insert(t.id).inserted, "unique track id")
                XCTAssertLessThanOrEqual(t.stepCount, ProgramTrack.maxSteps)
                XCTAssertEqual(t.steps.count, t.stepCount)
                XCTAssertTrue(t.steps.allSatisfy { (0...1).contains($0) })
                XCTAssertTrue(t.enabled); XCTAssertFalse(t.target.isEmpty)
                XCTAssertEqual(t.riseBeats, 0, "\(s.name)/\(t.name): nothing counts from the press, every scene loops")
                XCTAssertFalse(t.name.isEmpty)
            }
        }
        XCTAssertNil(ClubSceneBank.scene(id: UUID()))
        // Round trip through the user's scene file format keeps everything, ids included.
        let data = try CustomSceneDocument.encode(ClubSceneBank.scenes)
        XCTAssertEqual(try CustomSceneDocument.decode(data), ClubSceneBank.scenes)
        // A user edit is a copy; the factory stays untouched.
        var edited = ClubSceneBank.scene(for: .aurora)
        edited.program?.tracks[0].floor = 0.9
        XCTAssertNotEqual(ClubSceneBank.scene(for: .aurora).program?.tracks[0].floor, 0.9)
    }

    /// Keys, MIDI pads and saved settings still name six slots: each one answers with the pad that
    /// stands in for it.
    func testEverySlotAnswersWithThePadThatStandsInForIt() {
        let standIn: [SceneID: SceneID] = [
            .ambra: .ambra, .sunset: .ambra, .pulse: .aurora, .chase: .chase, .aurora: .aurora, .respiro: .respiro,
        ]
        for slot in SceneID.allCases {
            let pad = standIn[slot]!
            XCTAssertEqual(SceneBank.pad(for: slot, origin: .club), pad)
            XCTAssertEqual(ClubSceneBank.scene(for: slot), ClubSceneBank.scene(for: pad), slot.rawValue)
            XCTAssertEqual(ClubSceneBank.scene(for: slot).presetSlot, pad)
            XCTAssertEqual(ClubSceneBank.subtitle(for: slot), ClubSceneBank.subtitle(for: pad))
            let sub = ClubSceneBank.subtitle(for: slot)
            XCTAssertFalse(sub.isEmpty); XCTAssertLessThanOrEqual(sub.count, 26)
            XCTAssertEqual(FactoryScenes.scene(for: slot, in: .club), ClubSceneBank.scene(for: pad))
            XCTAssertEqual(FactoryScenes.subtitle(for: slot, in: .club), ClubSceneBank.subtitle(for: pad))
        }
        XCTAssertEqual(Set(Self.pads.map { ClubSceneBank.subtitle(for: $0) }).count, 4, "one line per pad")
        XCTAssertEqual(ClubSceneBank.subtitle(for: .chase), "Laser · lights low")
    }

    /// A bank of the user's that starts from the EDM scenes has the same four pads under ids of its own.
    func testAUserBankFromTheEDMScenesHasTheSameFourPads() throws {
        let user = SceneBankInfo(id: try XCTUnwrap(SceneBank(rawValue: "user-edm")), name: "Mine", origin: .club)
        XCTAssertEqual(user.pads, Self.pads)
        var ids = Set<UUID>()
        for slot in SceneID.allCases {
            let pad = user.pad(for: slot)
            let scene = FactoryScenes.scene(for: slot, in: user)
            XCTAssertEqual(scene, FactoryScenes.scene(for: pad, in: user), "\(slot.rawValue) plays its pad")
            XCTAssertEqual(scene.presetSlot, pad)
            XCTAssertEqual(scene.presetBank, user.id)
            XCTAssertEqual(scene.program, ClubSceneBank.scene(for: pad).program)
            XCTAssertEqual(scene.name, ClubSceneBank.scene(for: pad).name)
            XCTAssertNotEqual(scene.id, ClubSceneBank.scene(for: pad).id, "never the identity of the bank it came from")
            XCTAssertEqual(FactoryScenes.scene(id: scene.id, banks: SceneBankInfo.builtIn + [user]), scene)
            XCTAssertEqual(FactoryScenes.subtitle(for: slot, in: user), ClubSceneBank.subtitle(for: pad))
            ids.insert(scene.id)
        }
        XCTAssertEqual(ids.count, 4)
    }

    // MARK: The rope (one light, one colour at a time)

    func testTheRopeRigIsOneRGBLight() {
        XCTAssertEqual(Self.ropeRig.groups.count, 1)
        XCTAssertEqual(Self.ropeRig.groups.first?.rgbCount, 1)
        XCTAssertEqual(Self.ropeRig.groups.first?.cobCount, 0)
    }

    /// Breakdown: a gradual glow. It never jumps, stays between about a quarter and 60 %, drifts through
    /// its three colours without ever turning white, and does not react to Energy.
    func testBreakdownOnTheRopeIsASlowGlowThatNeverJumps() {
        for energy in [0, 0.7, 1.0] {
            // 96 beats: two rounds of the three colours.
            let steps = ropeSteps(.ambra, beats: 96, energy: energy)
            let levels = steps.map(\.peak)
            XCTAssertGreaterThanOrEqual(levels.min()!, 0.22, "never near dark")
            XCTAssertLessThanOrEqual(levels.max()!, 0.62, "never bright")
            XCTAssertGreaterThan(levels.max()!, 0.55, "breathes up to about 60 %")
            XCTAssertLessThan(levels.min()!, 0.32, "and down to about a quarter")
            for (a, b) in zip(steps, steps.dropFirst()) {
                XCTAssertLessThanOrEqual(abs(a.peak - b.peak), 0.06, "no step-to-step jump in level (limit 0.15)")
                for d in [a.r - b.r, a.g - b.g, a.b - b.b] {
                    XCTAssertLessThanOrEqual(abs(d), 0.06, "no step-to-step jump in colour")
                }
            }
            XCTAssertTrue(steps.allSatisfy { min($0.r, $0.g, $0.b) <= 0.45 * $0.peak }, "no white")
            XCTAssertEqual(steps, ropeSteps(.ambra, beats: 96, energy: 0.7), "Energy changes nothing")
        }
        // The breath is slow: one swell every 8 beats.
        let fine = stride(from: 0.0, to: 48, by: 1.0 / 16).map { rope(.ambra, $0).peak }
        let crests = (1..<fine.count - 1).filter { fine[$0] > fine[$0 - 1] && fine[$0] >= fine[$0 + 1] && fine[$0] > 0.5 }
        XCTAssertEqual(crests.count, 6)
        // The colour holds for 16 beats and comes round after 48.
        XCTAssertGreaterThan(hueDistance(rope(.ambra, 5), rope(.ambra, 21)), 0.08)
        XCTAssertGreaterThan(hueDistance(rope(.ambra, 21), rope(.ambra, 37)), 0.08)
        XCTAssertGreaterThan(hueDistance(rope(.ambra, 37), rope(.ambra, 53)), 0.08)
        // Every colour is brightest in blue, so the level does not sag while one fades into the next.
        XCTAssertTrue(ropeSteps(.ambra, beats: 48, energy: 0.7).allSatisfy { $0.b == $0.peak })
        XCTAssertLessThan(hueDistance(rope(.ambra, 5), rope(.ambra, 13)), 0.01, "one colour through a 16-beat phrase")
        XCTAssertEqual(rope(.ambra, 5.3), rope(.ambra, 53.3))
    }

    /// Build: a 16-beat loop that keeps rising. The peak of every bar is higher than the bar before,
    /// the last bar plays eighths up to full, then it starts again; it is the same loop at any Energy.
    func testBuildOnTheRopeRisesBarByBarThroughALoopOfSixteenBeats() {
        for energy in [0, 0.7, 1.0] {
            let levels = ropeSteps(.aurora, beats: 32, energy: energy).map(\.peak)
            for loop in 0..<2 {
                let bars = (0..<4).map { bar in levels[(loop * 16 + bar * 4) * 4..<(loop * 16 + bar * 4 + 4) * 4].max()! }
                for (a, b) in zip(bars, bars.dropFirst()) {
                    XCTAssertGreaterThan(b, a + 0.1, "energy \(energy), loop \(loop): bar peaks \(bars)")
                }
                XCTAssertLessThan(bars[0], 0.5, "starts low")
                XCTAssertEqual(bars[3], 1, accuracy: 1e-6, "ends at full")
                // A pulse on every beat, each one above the beat before.
                let beats = (0..<16).map { levels[(loop * 16 + $0) * 4] }
                for (a, b) in zip(beats, beats.dropFirst()) { XCTAssertGreaterThan(b, a, "beat pulses \(beats)") }
            }
            XCTAssertGreaterThanOrEqual(levels.min()!, 0.1, "never dark")
            XCTAssertEqual(Array(levels[0..<64]), Array(levels[64..<128]), "the loop repeats")
            XCTAssertEqual(levels, ropeSteps(.aurora, beats: 32, energy: 0.7).map(\.peak), "Energy changes nothing")
        }
        // Quarters in the first three bars, eighths in the last.
        func crests(from start: Double) -> Int {
            let ys = stride(from: start - 0.25, to: start + 3.76, by: 1.0 / 32).map { rope(.aurora, $0).peak }
            return (1..<ys.count - 1).filter { ys[$0] > ys[$0 - 1] && ys[$0] >= ys[$0 + 1] }.count
        }
        XCTAssertEqual([0, 4, 8, 12].map { crests(from: 16 + $0) }, [4, 4, 4, 8])
        // The last bar never falls back to the floor between its pulses: the tension stays up.
        let lastBar = stride(from: 12.0, to: 16, by: 1.0 / 16).map { rope(.aurora, $0).peak }
        let firstBar = stride(from: 0.5, to: 4, by: 1.0 / 16).map { rope(.aurora, $0).peak }
        XCTAssertGreaterThan(lastBar.min()!, 0.3)
        XCTAssertLessThan(firstBar.min()!, 0.2)
        let troughs = [12.44, 13.44, 14.44, 15.44].map { rope(.aurora, $0).peak }
        for (a, b) in zip(troughs, troughs.dropFirst()) {
            XCTAssertGreaterThanOrEqual(b, a, "the roll falls back less and less: \(troughs)")
        }
        // The colour climbs with the level: cool, then hot.
        XCTAssertGreaterThan(rope(.aurora, 1).b, rope(.aurora, 1).r + 0.2, "cool at the start")
        XCTAssertGreaterThan(rope(.aurora, 15).r, rope(.aurora, 15).b + 0.4, "hot at the end")
        XCTAssertTrue(ropeSteps(.aurora, beats: 16, energy: 0.7).allSatisfy { min($0.r, $0.g, $0.b) <= 0.45 }, "never white")
    }

    /// Drop: half-time weight. Full hits on beats 1 and 3, ghost hits on 2 and 4 that follow Energy, a
    /// floor it never falls below, one colour per bar and an impact every 16 beats.
    func testDropOnTheRopeHitsOnOneAndThreeWithGhostsOnTwoAndFour() {
        let floor = 0.1
        for energy in [0.7, 1.0] {
            let steps = ropeSteps(.respiro, beats: 32, energy: energy)
            let levels = steps.map(\.peak)
            XCTAssertGreaterThanOrEqual(levels.min()!, floor, "never below its floor")
            for bar in 0..<8 {
                let at = { (beat: Int, quarter: Int) in levels[(bar * 4 + beat) * 4 + quarter] }
                let impact = bar % 4 == 0
                for main in [0, 2] {
                    XCTAssertEqual(at(main, 0), 1, accuracy: 1e-6, "bar \(bar + 1): full on beat \(main + 1)")
                    XCTAssertEqual(levels[(bar * 4 + main) * 4..<(bar * 4 + main + 1) * 4].max()!, at(main, 0), "the peak is on the beat")
                }
                for ghost in [1, 3] {
                    let tag = "energy \(energy), bar \(bar + 1), beat \(ghost + 1)"
                    XCTAssertLessThan(at(ghost, 0), 0.75, "\(tag): weaker than 1 and 3")
                    XCTAssertLessThan(at(ghost, 0), min(at(0, 0), at(2, 0)) - 0.25, tag)
                    // The impact's tail covers the first ghost of its bar.
                    guard !(impact && ghost == 1) else { continue }
                    XCTAssertEqual(at(ghost, 0), 0.5 * energy, accuracy: 0.02, "\(tag): a ghost hit that follows Energy")
                    XCTAssertGreaterThan(at(ghost, 0), at(ghost - 1, 3) + 0.1, "\(tag): a hit, not just a tail")
                }
                // Between the hits the light comes down: the weight is in the contrast.
                XCTAssertLessThan(at(1, 3), 0.3, "bar \(bar + 1): down before beat 3")
                XCTAssertLessThan(at(3, 3), 0.3, "bar \(bar + 1): down before the next bar")
            }
            // One colour per bar, changing with every bar (seen on beat 3, clear of the impact).
            let barColours = (0..<8).map { steps[($0 * 4 + 2) * 4] }
            for (a, b) in zip(barColours, barColours.dropFirst()) { XCTAssertGreaterThan(hueDistance(a, b), 0.15) }
            for bar in 0..<8 {
                let ghost = steps[(bar * 4 + 3) * 4]
                XCTAssertLessThan(hueDistance(ghost, barColours[bar]), 0.08, "bar \(bar + 1): the ghost keeps the bar's colour")
            }
            // The impact: every 16 beats, in its own colour, with a longer tail than a plain hit.
            for beat in [0, 16] {
                XCTAssertGreaterThan(hueDistance(steps[beat * 4], steps[(beat + 4) * 4]), 0.1)
                XCTAssertGreaterThan(hueDistance(steps[beat * 4], steps[(beat + 8) * 4]), 0.05)
                XCTAssertGreaterThan(levels[(beat + 1) * 4], levels[(beat + 9) * 4] + 0.1, "the impact rings on")
            }
            XCTAssertEqual(hueDistance(steps[0], steps[64]), 0, accuracy: 1e-9)
            XCTAssertTrue(steps.allSatisfy { min($0.r, $0.g, $0.b) <= 0.45 }, "never white")
        }
        XCTAssertEqual(rope(.respiro, 5, energy: 0).peak, rope(.respiro, 4.99, energy: 0).peak, accuracy: 0.03, "no ghosts at Energy 0")
        XCTAssertEqual(rope(.respiro, 9.3), rope(.respiro, 25.3), "a phrase of 16 beats")
    }

    /// Drop 2: the laser is the show. The rope sits at a floor of 4 %, is nudged to about 10 % on beats
    /// 1 and 3 and comes back down, in one deep colour that changes every 8 beats. Never above 12 % at
    /// any Energy, never white, never dark.
    func testDropTwoOnTheRopeIsADimGlowNudgedOnOneAndThree() {
        let floor = 0.04, ceiling = 0.12
        for energy in [0.7, 1.0] {
            let steps = ropeSteps(.chase, beats: 32, energy: energy)
            let levels = steps.map(\.peak)
            XCTAssertEqual(levels.min()!, floor, accuracy: 1e-6, "energy \(energy): it rests on its floor")
            XCTAssertLessThanOrEqual(levels.max()!, ceiling, "energy \(energy): very, very dim")
            let nudge = floor + 0.078 * energy
            for bar in 0..<8 {
                let at = { (beat: Int, quarter: Int) in levels[(bar * 4 + beat) * 4 + quarter] }
                for main in [0, 2] {
                    let tag = "energy \(energy), bar \(bar + 1), beat \(main + 1)"
                    XCTAssertEqual(at(main, 0), nudge, accuracy: 1e-6, "\(tag): the nudge follows Energy")
                    let twoBeats = levels[(bar * 4 + main) * 4..<(bar * 4 + main + 2) * 4]
                    XCTAssertEqual(twoBeats.max()!, at(main, 0), "\(tag): the peak is on the beat")
                    XCTAssertGreaterThan(at(main, 0), floor + 0.045, "\(tag): seen above the floor")
                    // A nudge, not a hit: it is already rising a quarter of a beat before.
                    let before = levels[((bar * 4 + main) * 4 + 127) % 128]
                    XCTAssertGreaterThan(before, floor + 0.02, tag)
                    XCTAssertLessThan(at(main, 0) - before, 0.045, "\(tag): no step up")
                }
                for off in [1, 3] {
                    let tag = "energy \(energy), bar \(bar + 1), beat \(off + 1)"
                    XCTAssertLessThan(at(off, 0), 0.06, "\(tag): nothing on 2 and 4")
                    XCTAssertLessThan(at(off, 0), at(off - 1, 3), "\(tag): still coming down")
                    XCTAssertEqual(at(off, 2), floor, accuracy: 1e-6, "\(tag): back on the floor before the next nudge")
                }
            }
            for (a, b) in zip(steps, steps.dropFirst()) {
                XCTAssertLessThanOrEqual(abs(a.peak - b.peak), 0.045, "energy \(energy): no step-to-step jump")
            }
            // One deep colour: saturated, never white.
            XCTAssertTrue(steps.allSatisfy { min($0.r, $0.g, $0.b) <= 0.15 * $0.peak }, "energy \(energy): no white")
            XCTAssertTrue(steps.allSatisfy { $0.w == 0 })
            // It holds through a phrase of 8 beats and is another one in the next; three come round after 24.
            let phrases = (0..<4).map { steps[($0 * 8 + 2) * 4] }
            for (a, b) in zip(phrases, phrases.dropFirst()) { XCTAssertGreaterThan(hueDistance(a, b), 0.06) }
            XCTAssertEqual(hueDistance(phrases[0], phrases[3]), 0, accuracy: 1e-9)
            for phrase in 0..<4 {
                for beat in [0, 4, 5] {
                    let colour = steps[(phrase * 8 + beat) * 4]
                    XCTAssertLessThan(hueDistance(colour, phrases[phrase]), 0.005, "phrase \(phrase + 1), beat \(beat + 1)")
                }
            }
        }
        // The nudges fade out with Energy; the floor stays.
        let low = ropeSteps(.chase, beats: 24, energy: 0)
        XCTAssertTrue(low.allSatisfy { abs($0.peak - floor) < 1e-6 }, "Energy 0: only the floor, never dark")
        for energy in stride(from: 0.0, through: 1.0, by: 0.1) {
            let levels = stride(from: 0.0, to: 24, by: 1.0 / 32).map { rope(.chase, $0, energy: energy).peak }
            XCTAssertLessThanOrEqual(levels.max()!, ceiling, "energy \(energy)")
            XCTAssertGreaterThanOrEqual(levels.min()!, floor - 1e-6, "energy \(energy)")
        }
        // Every colour is brightest in blue, so the level does not sag while one fades into the next.
        XCTAssertTrue(ropeSteps(.chase, beats: 24, energy: 0.7).allSatisfy { $0.b == $0.peak })
    }

    /// The user's rig is the rope next to the laser: the rope does there exactly what it does alone.
    func testDropTwoOnTheRopeNextToTheLaserIsTheSame() throws {
        let patch = RopeRig.laserAndRopePatch()
        let rig = PatchRig(patch: patch, library: Self.library).spatial
        let look = SceneLook(ClubSceneBank.scene(for: .chase), rig: rig)
        let group = try XCTUnwrap(rig.groups.firstIndex { $0.id == RopeRig.group })
        for beat in stride(from: 0.0, to: 24, by: 0.25) {
            let f = look.render(.chase, SceneContext(beat: beat, phrase: beat, energy: 0.7, minAttack: 0.06))
            XCTAssertEqual(f.groups[group].light.rgb[0], rope(.chase, beat), "beat \(beat)")
        }
    }

    /// Auto holds a scene for anything from a few seconds to a minute: every scene is a loop, the same
    /// after a minute as in its first bars.
    func testEverySceneLoopsForAsLongAsItIsHeld() {
        for (slot, period) in [(SceneID.ambra, 48.0), (.aurora, 16), (.respiro, 16), (.chase, 24)] {
            for beat in stride(from: 0.0, to: period, by: 0.37) {
                let a = rope(slot, beat), b = rope(slot, beat + 3 * period)
                for (x, y) in [(a.r, b.r), (a.g, b.g), (a.b, b.b)] { XCTAssertEqual(x, y, accuracy: 1e-9, "\(slot.rawValue) at \(beat)") }
                assertSame(frame(slot, beat), frame(slot, beat + 3 * period), "\(slot.rawValue) at \(beat)")
            }
        }
    }

    /// The traces the scenes are judged by, one line per beat: level and colour of the rope at each
    /// quarter of the beat. Printed on request only.
    func testPrintTheRopeTraces() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["RAYS_PRINT_EDM_TRACE"] == "1", "set RAYS_PRINT_EDM_TRACE=1 to print")
        func hex(_ c: LightColor) -> String {
            String(format: "%02X%02X%02X", Int((c.r * 255).rounded()), Int((c.g * 255).rounded()), Int((c.b * 255).rounded()))
        }
        var out = ["EDM-TRACE-BEGIN"]
        for slot in Self.pads {
            for energy in [0.7, 1.0] {
                out.append("\(ClubSceneBank.scene(for: slot).name), Energy \(energy): beat | level #colour at +0, +¼, +½, +¾")
                let steps = ropeSteps(slot, beats: 32, energy: energy)
                for beat in 0..<32 {
                    let cells = (0..<4).map { q -> String in
                        let c = steps[beat * 4 + q]
                        return String(format: "%.2f #", c.peak) + hex(c)
                    }
                    out.append(String(format: "%2d | ", beat + 1) + cells.joined(separator: "  "))
                }
            }
        }
        out.append("EDM-TRACE-END")
        print(out.joined(separator: "\n"))
    }

    // MARK: A rig of bars (the classic three positions)

    func testBreakdownOnBarsIsAWaveOfColourWithoutWhite() {
        let frames = stride(from: 0.0, to: 48, by: 1.0 / 8).map { frame(.ambra, $0) }
        for f in frames {
            XCTAssertTrue(cobs(f).allSatisfy { $0 == 0 }, "no white")
            XCTAssertTrue(rgbPeaks(f).allSatisfy { $0 <= 0.62 })
            XCTAssertGreaterThanOrEqual(rgbPeaks(f).max()!, 0.22, "some light everywhere on the stage, always")
        }
        // Every light breathes like the rope, a little later the further right it stands.
        let left = frames.map { $0.left.rgb[0].peak }, right = frames.map { $0.right.rgb[0].peak }
        XCTAssertGreaterThan(left.min()!, 0.22); XCTAssertGreaterThan(right.min()!, 0.22)
        XCTAssertGreaterThan(zip(left, right).map { abs($0 - $1) }.max()!, 0.2, "the swell travels across the stage")
        XCTAssertEqual(frame(.ambra, 20).left.rgb[0].peak, frame(.ambra, 23.5).right.rgb[0].peak, accuracy: 1e-9)
    }

    func testBuildOnBarsBloomsFromTheCentreAndRollsLeftAndRight() {
        // Quarters: the bottom of the centre first, the sides last.
        let pulse = frame(.aurora, 5)
        XCTAssertEqual(seg(pulse, 2), 0.53, accuracy: 1e-6); XCTAssertEqual(seg(pulse, 3), 0.53, accuracy: 1e-6)
        XCTAssertGreaterThan(seg(pulse, 2), pulse.left.rgb[0].peak + 0.15, "the sides follow the centre")
        XCTAssertEqual(seg(frame(.aurora, 5), 2), frame(.aurora, 5.15).left.rgb[0].peak, accuracy: 1e-6)
        XCTAssertEqual(frame(.aurora, 5.15).left.rgb[0].peak, frame(.aurora, 5.15).right.rgb[0].peak, accuracy: 1e-9)
        // The last bar: eighths alternate between the left and the right half of the stage.
        let on = frame(.aurora, 15), off = frame(.aurora, 15.5)
        XCTAssertGreaterThan(on.left.rgb[0].peak, on.right.rgb[0].peak + 0.2)
        XCTAssertGreaterThan(off.right.rgb[0].peak, off.left.rgb[0].peak + 0.2)
        full(on.left.rgb[0].peak); full(seg(on, 5)); full(seg(on, 3))
        full(off.right.rgb[0].peak, "the last eighth is full"); full(seg(off, 0)); full(seg(off, 2))
        let frames = stride(from: 0.0, to: 16, by: 1.0 / 16).map { frame(.aurora, $0) }
        XCTAssertTrue(frames.allSatisfy { cobs($0).allSatisfy { $0 == 0 } }, "white is kept for the drop")
        XCTAssertTrue(frames.allSatisfy { rgbPeaks($0).min()! >= 0.1 }, "never dark anywhere")
    }

    func testDropIsDarkThenImpactsEverythingThenPlaysHalfTime() {
        func drop(_ phrase: Double) -> RigFrame { frame(.respiro, 200 + phrase, phrase: phrase) }
        XCTAssertTrue(rgbPeaks(drop(-0.5)).allSatisfy { $0 == 0 } && cobs(drop(-0.5)).allSatisfy { $0 == 0 }, "dark gate")
        let edge = rgbPeaks(drop(-0.03)).max()!
        XCTAssertGreaterThan(edge, 0); XCTAssertLessThan(edge, 0.5)

        let hit = drop(0)
        XCTAssertTrue(rgbPeaks(hit).allSatisfy { abs($0 - 1) < 1e-6 }, "every RGB at 255 on the downbeat")
        XCTAssertEqual(hit.center.cob, [1, 1, 1]); XCTAssertEqual(hit.left.cob[0], 0)
        XCTAssertGreaterThan(hit.left.rgb[0].r, hit.left.rgb[0].b + 0.4, "gold impact, not white")
        XCTAssertLessThan(drop(2).center.cob.max()!, 0.01, "the white is short")

        // A plain bar: the hit blooms from the bottom of the centre to the sides.
        full(seg(drop(4), 2)); full(seg(drop(4), 3))
        XCTAssertLessThan(drop(4).left.rgb[0].peak, 0.9)
        full(drop(4.12).left.rgb[0].peak); full(drop(4.12).right.rgb[0].peak)
        full(seg(drop(6), 2), "beat 3")
        XCTAssertEqual(seg(drop(5), 2), 0.35, accuracy: 0.01, "ghost on beat 2 follows Energy")
        XCTAssertEqual(seg(frame(.respiro, 205, phrase: 5, energy: 1), 2), 0.5, accuracy: 0.01)
        XCTAssertLessThan(seg(drop(5.9), 2), 0.2, "down before beat 3")
        full(seg(drop(16), 2)); XCTAssertEqual(drop(16).center.cob, [1, 1, 1], "the impact comes back every 16 beats")
        XCTAssertEqual(drop(8).center.cob, [0, 0, 0])

        let samples = stride(from: 0.0, to: 16, by: 1 / 30).map { drop($0) }
        XCTAssertTrue(samples.allSatisfy { rgbPeaks($0).min()! >= 0.1 }, "the floor reaches every light")
        let whiteFrames = samples.filter { $0.center.cob.reduce(0, +) / 3 > 0.5 }.count
        XCTAssertLessThan(Double(whiteFrames) / Double(samples.count), 0.1, "not a permanent white")
        let flat = samples.filter { rgbPeaks($0).allSatisfy { $0 > 0.9 } }.count
        XCTAssertLessThan(Double(flat) / Double(samples.count), 0.2, "full only on the hits")
    }

    /// Drop 2 on bars: the same dim glow on every light, and the nudge travels slowly from the left to
    /// the right instead of hitting in place. No white anywhere.
    func testDropTwoOnBarsIsADimWaveThatTravelsSlowly() {
        let times = Array(stride(from: 0.0, to: 24, by: 1.0 / 8))
        let frames = times.map { frame(.chase, $0, energy: 1) }
        for f in frames {
            XCTAssertTrue(cobs(f).allSatisfy { $0 == 0 }, "no white")
            XCTAssertTrue(rgbPeaks(f).allSatisfy { $0 <= 0.12 }, "very dim everywhere")
            XCTAssertTrue(rgbPeaks(f).allSatisfy { $0 >= 0.04 - 1e-6 }, "every light glows, always")
            XCTAssertTrue(([f.left, f.center, f.right].flatMap(\.rgb)).allSatisfy { min($0.r, $0.g, $0.b) <= 0.15 * $0.peak })
        }
        // Each light does what the rope does, half a beat later than its neighbour on the left. Across
        // the stage the centre's segments run from its sixth (left) to its first (right).
        for beat in [0.0, 1.25, 6.5, 7.75] {
            let level = rope(.chase, beat).peak
            XCTAssertEqual(frame(.chase, beat).left.rgb[0], rope(.chase, beat))
            for k in 0..<6 { XCTAssertEqual(seg(frame(.chase, beat + 0.5 * Double(6 - k)), k), level, accuracy: 1e-9, "segment \(k)") }
            XCTAssertEqual(frame(.chase, beat + 3.5).right.rgb[0].peak, level, accuracy: 1e-9)
        }
        // The crest of the nudge moves one light to the right every half beat.
        for (step, beat) in [2.0, 2.5, 3.0, 3.5].enumerated() {
            let f = frame(.chase, beat, energy: 1)
            let peaks = ([f.left.rgb[0]] + f.center.rgb.reversed() + [f.right.rgb[0]]).map(\.peak)
            XCTAssertEqual(peaks[step], peaks.max()!, accuracy: 1e-9, "beat \(beat)")
            XCTAssertGreaterThan(peaks[step], peaks[(step + 2) % 8] + 0.05, "beat \(beat): one part of the stage at a time")
        }
        // Slow: no light changes by more than a hair between two frames at 30 fps and 150 BPM.
        let fine = stride(from: 0.0, to: 24, by: 150.0 / 60 / 30).map { frame(.chase, $0, energy: 1) }
        for (a, b) in zip(fine, fine.dropFirst()) {
            XCTAssertLessThanOrEqual(zip(rgbPeaks(a), rgbPeaks(b)).map { abs($0 - $1) }.max()!, 0.025, "nothing punchy")
        }
    }

    func testBuildToDropGestureThroughTheSequencer() {
        let build = looks[.aurora]!, drop = looks[.respiro]!
        var seq = SceneSequencer(scene: .ambra, rate: 0.25)
        seq.request(.aurora, look: build, beat: 100.37, now: 0, gridTrusted: true, rateOverride: 1, forceRestart: true)
        seq.advance(beat: 110, bpm: 145, now: 4.0, gridTrusted: true)
        XCTAssertTrue(seq.isRateLocked)
        // Beat 110 is beat 15 of the loop on the grid: real 1× beats, whatever the user's rate.
        assertSame(seq.render(beat: 110, energy: 0.7, now: 4.0), frame(.aurora, 110, phrase: 110 - 100.87))
        XCTAssertGreaterThan(seq.render(beat: 110, energy: 0.7, now: 4.0).left.rgb[0].peak, 0.9)
        seq.request(.respiro, look: drop, beat: 114, now: 5.6, gridTrusted: true, rateOverride: 1, forceRestart: true)
        XCTAssertTrue(seq.pendingIsDownbeat)
        seq.advance(beat: 115.95, bpm: 145, now: 6.4, gridTrusted: true)
        XCTAssertLessThan(rgbPeaks(seq.render(beat: 115.95, energy: 0.7, now: 6.4)).max()!, 0.06, "pre-drop dip")
        seq.advance(beat: 116, bpm: 145, now: 6.42, gridTrusted: true)
        let f = seq.render(beat: 116, energy: 0.7, now: 6.42)
        XCTAssertTrue(rgbPeaks(f).allSatisfy { $0 > 0.999 }); XCTAssertEqual(f.center.cob, [1, 1, 1])
        XCTAssertEqual(seq.patternBeat(beat: 117), 1)
    }

    // MARK: Tempo, 30 Hz sampling, safety

    /// 30 fps frames at each tempo: bounded output, the full hits of Build and Drop caught, a Breakdown
    /// that never steps, white never strobing fast or sitting on, RGB never washed to white.
    func testThirtyFPSAtEachTempoCatchesTheHitsAndNeverStrobesWhite() {
        for bpm in bpms {
            let step = bpm / 60 / 30
            for slot in Self.pads {
                let tag = "\(slot.rawValue) @ \(Int(bpm))"
                let beats = Array(stride(from: 0.0137, to: 48, by: step))
                let frames = beats.map { frame(slot, $0) }
                XCTAssertTrue(frames.allSatisfy(bounded), tag)
                /// The brightest centre segment the frames near `beat` show.
                func caught(_ beat: Double) -> Double {
                    zip(beats, frames).filter { abs($0.0 - beat - 0.05) < 0.08 }.map { $0.1.center.rgb.map(\.peak).max()! }.max() ?? 0
                }
                switch slot {
                case .ambra:
                    for (a, b) in zip(frames, frames.dropFirst()) {
                        let change = zip(rgbPeaks(a), rgbPeaks(b)).map { abs($0 - $1) }.max()!
                        XCTAssertLessThanOrEqual(change, 0.03, "\(tag): no visible step between two frames")
                    }
                case .aurora:
                    for k in stride(from: 15.0, to: 48, by: 16) { XCTAssertGreaterThan(caught(k), 0.9, "\(tag): top of the loop at \(k)") }
                case .respiro:
                    for k in stride(from: 0.0, to: 48, by: 2) { XCTAssertGreaterThan(caught(k), 0.97, "\(tag): full hit on beat \(k)") }
                case .chase:
                    XCTAssertTrue(frames.allSatisfy { rgbPeaks($0).max()! <= 0.12 && cobs($0).allSatisfy { $0 == 0 } }, tag)
                    for (a, b) in zip(frames, frames.dropFirst()) {
                        let change = zip(rgbPeaks(a), rgbPeaks(b)).map { abs($0 - $1) }.max()!
                        XCTAssertLessThanOrEqual(change, 0.02, "\(tag): no visible step between two frames")
                    }
                default: break
                }

                let seconds = Double(frames.count) / 30
                for e in 0..<5 {
                    var onsets = 0, armed = true
                    for f in frames {
                        let v = cobs(f)[e]
                        if armed && v > 0.7 { onsets += 1; armed = false } else if v < 0.3 { armed = true }
                    }
                    XCTAssertLessThanOrEqual(Double(onsets) / seconds, 0.5, "\(tag): COB \(e) flashes on the impact only")
                }
                let meanCOB = frames.map { cobs($0).reduce(0, +) / 5 }
                XCTAssertLessThan(meanCOB.reduce(0, +) / Double(frames.count), 0.1, "\(tag): no standing white")
                let washed = frames.flatMap { [$0.left, $0.center, $0.right].flatMap(\.rgb) }.filter { min($0.r, $0.g, $0.b) > 0.8 }
                XCTAssertTrue(washed.isEmpty, "\(tag): RGB keeps its colour")
            }
        }
    }

    /// The real 30 Hz engine (sequencer, master, DMX composer) at each tempo, on the classic rig and on
    /// the rope.
    func testEngineOutputAtEachTempo() {
        for bpm in bpms {
            for slot in Self.pads {
                for rope in [false, true] {
                    let clock = ManualClock()
                    clock.now = 0
                    let engine = LightEngine(
                        tempo: LocalTempoClock(bpm: bpm, now: { clock.now }), transport: FakeTransport(),
                        library: Self.library, clock: { clock.now }, runsTimer: false)
                    var patch = rope ? RopeRig.ropeOnlyPatch() : VarytecRig.referenceRig()
                    patch.setConfirmed(true, library: Self.library)
                    engine.setPatch(patch)
                    engine.setMaster(1)
                    engine.setEnergy(0.7)
                    var snap = EngineSnapshot()
                    engine.onSnapshot = { snap = $0 }
                    engine.setScene(slot, look: ClubSceneBank.scene(for: slot), immediate: true)
                    var rgb = 0.0, low = 1.0, cob = 0.0, ok = true
                    for i in 0..<Int(17 * 60 / bpm * 30) {
                        clock.now = Double(i) / 30
                        engine.stepForTesting()
                        let fx = snap.fixtures
                        guard fx.count == (rope ? 1 : 3) else { ok = false; break }
                        let values = fx.flatMap { $0.rgb.flatMap { [$0.r, $0.g, $0.b] } + $0.cob }
                        ok = ok && values.allSatisfy { $0.isFinite && (0...1).contains($0) }
                        let peaks = fx.flatMap { $0.rgb.map(\.peak) }
                        rgb = max(rgb, peaks.max() ?? 0)
                        low = min(low, peaks.max() ?? 0)
                        cob = max(cob, fx.flatMap(\.cob).max() ?? 0)
                    }
                    let tag = "\(slot.rawValue) @ \(Int(bpm)) \(rope ? "rope" : "bars")"
                    XCTAssertTrue(ok, tag)
                    XCTAssertNotNil(snap.patternBeat, tag)
                    // Drop 2 rests on 4 %: 10 of 255 on the wire.
                    XCTAssertGreaterThan(low, slot == .chase ? 0.035 : 0.09, "\(tag): never dark")
                    switch slot {
                    case .ambra:
                        XCTAssertGreaterThan(rgb, 0.55, tag); XCTAssertLessThan(rgb, 0.63, tag); XCTAssertEqual(cob, 0, tag)
                    case .aurora:
                        XCTAssertGreaterThan(rgb, 0.97, tag); XCTAssertEqual(cob, 0, tag)
                    case .chase:
                        XCTAssertGreaterThan(rgb, 0.08, tag); XCTAssertLessThanOrEqual(rgb, 0.12, tag); XCTAssertEqual(cob, 0, tag)
                    default:
                        XCTAssertGreaterThan(rgb, 0.97, tag)
                        if !rope { XCTAssertGreaterThan(cob, 0.97, tag) }
                    }
                }
            }
        }
    }

    func assertSame(_ a: RigFrame, _ b: RigFrame, _ msg: String = "", line: UInt = #line) {
        for (p, q) in zip([a.left, a.center, a.right], [b.left, b.center, b.right]) {
            for (c, d) in zip(p.rgb, q.rgb) {
                XCTAssertEqual(c.r, d.r, accuracy: 1e-6, msg, line: line); XCTAssertEqual(c.g, d.g, accuracy: 1e-6, line: line)
                XCTAssertEqual(c.b, d.b, accuracy: 1e-6, line: line)
            }
            for (c, d) in zip(p.cob, q.cob) { XCTAssertEqual(c, d, accuracy: 1e-6, msg, line: line) }
        }
    }
}
