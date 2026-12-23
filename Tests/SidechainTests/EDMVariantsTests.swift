import XCTest

@testable import SidechainCore
@testable import SidechainEngine

/// The trial scenes of the EDM bank (`EDMVariants`): five each of Breakdown, Build and Drop, as they
/// really render on the rope (one light that shows a single colour).
final class EDMVariantsTests: XCTestCase {
    static let ropeRig = ClubSceneBankTests.ropeRig
    /// The level no variant falls below, per pad.
    static let floors: [SceneID: Double] = [.ambra: 0.2, .aurora: 0.3, .respiro: 0.35]

    /// The rope's colour at `beat`. The phrase is given a different count on purpose: a scene that
    /// plays on any beat must not look at it.
    private func rope(_ scene: CustomScene, _ beat: Double, phrase: Double = -3.3) -> LightColor {
        let look = SceneLook(scene, rig: Self.ropeRig)
        return look.render(scene.base, SceneContext(beat: beat, phrase: phrase, energy: 0.7, minAttack: 0.06)).groups[0].light.rgb[0]
    }

    /// Sixteen steps per beat over `beats` beats.
    private func trace(_ scene: CustomScene, beats: Int = 32) -> [LightColor] {
        let look = SceneLook(scene, rig: Self.ropeRig)
        return (0..<beats * 16).map { step in
            let ctx = SceneContext(beat: Double(step) / 16, phrase: -3.3, energy: 0.7, minAttack: 0.06)
            return look.render(scene.base, ctx).groups[0].light.rgb[0]
        }
    }

    private func hue(_ c: LightColor) -> Double {
        let hi = max(c.r, c.g, c.b), lo = min(c.r, c.g, c.b)
        guard hi - lo > 1e-9 else { return 0 }
        let d = hi - lo
        let h = hi == c.r ? (c.g - c.b) / d : (hi == c.g ? 2 + (c.b - c.r) / d : 4 + (c.r - c.g) / d)
        return (h / 6 + 1).truncatingRemainder(dividingBy: 1)
    }

    /// How many of twenty-four slices of the colour wheel the trace visits while it is bright enough to tell.
    private func hues(_ trace: [LightColor]) -> Int {
        Set(trace.filter { $0.peak > 0.15 && max($0.r, $0.g, $0.b) - min($0.r, $0.g, $0.b) > 0.05 }.map { Int(hue($0) * 24) % 24 }).count
    }

    func testThereAreFiveOfEachWithStableIdentities() {
        XCTAssertEqual(EDMVariants.pads, [.ambra, .aurora, .respiro])
        XCTAssertEqual(EDMVariants.all.count, 15)
        XCTAssertEqual(Set(EDMVariants.all.map(\.id)).count, 15)
        XCTAssertEqual(Set(EDMVariants.all.map(\.name)).count, 15)
        XCTAssertEqual(EDMVariants.variants(for: .chase), [], "Drop 2 has none")
        XCTAssertEqual(EDMVariants.variants(for: .pulse), [])
        for (pad, title) in [(SceneID.ambra, "Breakdown"), (.aurora, "Build"), (.respiro, "Drop")] {
            let variants = EDMVariants.variants(for: pad)
            XCTAssertEqual(variants.count, EDMVariants.count)
            for scene in variants {
                XCTAssertTrue(scene.name.hasPrefix(title + " · "), scene.name)
                XCTAssertEqual(scene.presetSlot, pad)
                XCTAssertEqual(scene.presetBank, .club)
                XCTAssertEqual(scene.base, pad)
                XCTAssertEqual(scene, scene.sanitized, "\(scene.name) is already what the app would save")
                XCTAssertEqual(EDMVariants.scene(id: scene.id), scene)
                let program = try! XCTUnwrap(scene.program)
                XCTAssertTrue(program.anyBeat, scene.name)
                XCTAssertEqual(program.baseLevel, 0)
                XCTAssertLessThanOrEqual(program.tracks.count, SceneProgram.maxTracks)
                XCTAssertEqual(Set(program.tracks.map(\.id)).count, program.tracks.count)
                XCTAssertTrue(program.tracks.allSatisfy { !$0.softFollowsEnergy }, "\(scene.name): the colours do not drift with Energy")
            }
        }
        // None of them takes the id of a factory scene of the bank, or of another launch of itself.
        XCTAssertTrue(Set(EDMVariants.all.map(\.id)).isDisjoint(with: Set(ClubSceneBank.scenes.map(\.id))))
        XCTAssertEqual(EDMVariants.all.map(\.id), EDMVariants.all.map(\.id))
        XCTAssertEqual(EDMVariants.all.first?.id, UUID(uuidString: "13013800-0000-4000-9001-000000000001"))
    }

    func testNoVariantEverGoesDarkOrWhite() {
        for scene in EDMVariants.all {
            let floor = Self.floors[scene.base]!
            let colours = trace(scene)
            let lowest = colours.map(\.peak).min()!
            XCTAssertGreaterThanOrEqual(lowest, floor - 1e-6, "\(scene.name) falls to \(lowest)")
            XCTAssertTrue(colours.allSatisfy { min($0.r, $0.g, $0.b) <= 0.5 && $0.w == 0 }, "\(scene.name): never white")
            XCTAssertTrue(colours.allSatisfy { [$0.r, $0.g, $0.b].allSatisfy { (0...1).contains($0) } })
        }
    }

    func testEveryVariantShowsMoreColoursThanAPaletteOfThree() {
        for scene in EDMVariants.all {
            XCTAssertGreaterThanOrEqual(hues(trace(scene)), 4, "\(scene.name)")
        }
        // The widest ones go round the whole wheel; the Ladder climbs from blue to red, two thirds of it.
        for (name, slices) in [("Breakdown · Spectrum", 12), ("Drop · Rainbow", 12), ("Drop · Storm", 12), ("Build · Ladder", 8)] {
            let scene = try! XCTUnwrap(EDMVariants.all.first { $0.name == name })
            XCTAssertGreaterThanOrEqual(hues(trace(scene)), slices, name)
        }
    }

    /// The Breakdowns are a glow: between 20 % and 45 %, with no step anywhere.
    func testTheBreakdownsAreDimAndSlow() {
        for scene in EDMVariants.variants(for: .ambra) {
            let levels = trace(scene, beats: 32).map(\.peak)
            XCTAssertLessThanOrEqual(levels.max()!, 0.46, scene.name)
            XCTAssertGreaterThanOrEqual(levels.max()!, 0.4, "\(scene.name) is not just a flat dim light")
            for (a, b) in zip(levels, levels.dropFirst()) {
                XCTAssertLessThan(abs(b - a), 0.03, "\(scene.name): no hit, a sixteenth of a beat apart")
            }
        }
    }

    /// Build and Drop pulse on every beat, and every beat is as strong as the next: a bar counted
    /// from the wrong beat cannot be seen. (Half-time hits every two beats and says so in its name.)
    func testBuildsAndDropsHitTheSameOnEveryBeat() {
        for scene in EDMVariants.variants(for: .aurora) + EDMVariants.variants(for: .respiro) {
            let halfTime = scene.name == "Drop · Half-time"
            let top = scene.base == .respiro ? 0.99 : 0.9
            for beat in 0..<16 {
                let level = rope(scene, Double(beat)).peak
                if halfTime && beat % 2 == 1 {
                    XCTAssertGreaterThanOrEqual(level, 0.55, "\(scene.name): the answer on beat \(beat)")
                } else {
                    XCTAssertGreaterThanOrEqual(level, top, "\(scene.name): beat \(beat) reads \(level)")
                }
            }
        }
    }

    /// Nothing counts from a bar or from the press: the picture depends on the beat grid alone, and
    /// it comes round within eight beats (sixteen for a Breakdown).
    func testEveryVariantLooksOnlyAtTheBeatGridAndRepeats() {
        for scene in EDMVariants.all {
            let loop = scene.base == .ambra ? 16.0 : 8.0
            for beat in stride(from: 0.0, to: 16, by: 0.37) {
                let now = rope(scene, beat)
                XCTAssertEqual(now, rope(scene, beat, phrase: 100.5), "\(scene.name): the bar count changes nothing")
                XCTAssertEqual(now, rope(scene, beat, phrase: -0.5), "\(scene.name): no dip before a downbeat")
                let later = rope(scene, beat + loop)
                for (x, y) in [(now.r, later.r), (now.g, later.g), (now.b, later.b)] {
                    XCTAssertEqual(x, y, accuracy: 1e-9, "\(scene.name) repeats after \(loop) beats")
                }
            }
        }
    }

    /// A Drop that plays on any beat does not wait for a downbeat: pressed anywhere in a bar it is
    /// playing a quarter of a beat later. The factory Drop still waits.
    func testAVariantOfTheDropStartsAtOnceAnywhereInTheBar() throws {
        let variant = SceneLook(try XCTUnwrap(EDMVariants.variants(for: .respiro).first))
        let factory = SceneLook(ClubSceneBank.scene(for: .respiro))
        for press in [100.2, 101.4, 102.6, 103.8] {
            var seq = SceneSequencer(scene: .ambra, rate: 1)
            seq.request(.respiro, look: variant, beat: press, now: 0, gridTrusted: true, rateOverride: 1, forceRestart: true)
            XCTAssertNil(seq.pendingScene, "pressed at \(press): nothing queued")
            XCTAssertFalse(seq.pendingIsDownbeat)
            seq.advance(beat: press + 0.3, bpm: 140, now: 0.13, gridTrusted: true)
            let frame = seq.render(beat: press + 0.3, energy: 0.7, now: 0.13)
            XCTAssertEqual(frame, variant.render(.respiro, SceneContext(beat: press + 0.3, phrase: 0, energy: 0.7, minAttack: 0.06)))
        }
        // The factory Drop pressed in the second half of a bar waits for the downbeat.
        var seq = SceneSequencer(scene: .ambra, rate: 1)
        seq.request(.respiro, look: factory, beat: 102.6, now: 0, gridTrusted: true, rateOverride: 1, forceRestart: true)
        XCTAssertEqual(seq.pendingScene, .respiro)
        XCTAssertTrue(seq.pendingIsDownbeat)
    }

    /// The factory Drop is queued for its downbeat and a look is chosen before it starts: the queued
    /// launch was timed for the factory scene, so it is made again and the look plays at once. The
    /// other way round, a look that is replaced by the factory Drop waits for the downbeat again.
    func testALookChosenWhileTheFactoryDropIsQueuedDoesNotWaitForTheDownbeat() throws {
        let variant = SceneLook(try XCTUnwrap(EDMVariants.variants(for: .respiro).first))
        let other = SceneLook(try XCTUnwrap(EDMVariants.variants(for: .respiro).last))
        let factory = SceneLook(ClubSceneBank.scene(for: .respiro))
        var seq = SceneSequencer(scene: .ambra, rate: 1)
        seq.request(.respiro, look: factory, beat: 102.6, now: 0, gridTrusted: true, rateOverride: 1)
        XCTAssertEqual(seq.pendingScene, .respiro)
        XCTAssertTrue(seq.pendingIsDownbeat)

        seq.request(.respiro, look: variant, beat: 102.8, now: 0.1, gridTrusted: true, rateOverride: 1)
        XCTAssertNil(seq.pendingScene, "nothing waits for beat 104 any more")
        XCTAssertFalse(seq.pendingIsDownbeat)
        seq.advance(beat: 103.1, bpm: 140, now: 0.25, gridTrusted: true)
        XCTAssertEqual(
            seq.render(beat: 103.1, energy: 0.7, now: 0.25),
            variant.render(.respiro, SceneContext(beat: 103.1, phrase: 0, energy: 0.7, minAttack: 0.06)),
            "the look is playing a quarter of a beat after it was chosen")

        // Another look of the same kind while this one plays: swapped in place, nothing queued.
        seq.request(.respiro, look: other, beat: 103.2, now: 0.3, gridTrusted: true, rateOverride: 1)
        XCTAssertNil(seq.pendingScene)
        XCTAssertEqual(
            seq.render(beat: 103.2, energy: 0.7, now: 0.3),
            other.render(.respiro, SceneContext(beat: 103.2, phrase: 0, energy: 0.7, minAttack: 0.06)))

        // Back to the factory Drop in the second half of a bar: it waits for its downbeat, as it always has.
        seq.request(.respiro, look: factory, beat: 106.6, now: 2, gridTrusted: true, rateOverride: 1)
        XCTAssertEqual(seq.pendingScene, .respiro)
        XCTAssertTrue(seq.pendingIsDownbeat)
    }

    /// A queued launch whose look changes without changing how it lines up with the grid keeps its
    /// time: an edit of the factory Drop made while it waits still starts on the downbeat.
    func testAQueuedLaunchKeepsItsTimeWhenTheNewLookWaitsTheSameWay() {
        let factory = ClubSceneBank.scene(for: .respiro)
        var edited = factory
        edited.name = "Edited"
        var seq = SceneSequencer(scene: .ambra, rate: 1)
        seq.request(.respiro, look: SceneLook(factory), beat: 102.6, now: 0, gridTrusted: true, rateOverride: 1)
        seq.request(.respiro, look: SceneLook(edited), beat: 102.9, now: 0.2, gridTrusted: true, rateOverride: 1)
        XCTAssertEqual(seq.pendingScene, .respiro)
        XCTAssertTrue(seq.pendingIsDownbeat)
        XCTAssertEqual(seq.look?.source.name, "Edited")
        // Still waiting just before the fade into beat 104, started once it is reached.
        seq.advance(beat: 103.7, bpm: 140, now: 0.55, gridTrusted: true)
        XCTAssertEqual(seq.pendingScene, .respiro)
        seq.advance(beat: 104, bpm: 140, now: 0.7, gridTrusted: true)
        XCTAssertNil(seq.pendingScene)
    }

    /// Pressing the pad of a running variant again changes nothing: it has no phrase to start again.
    func testPressingARunningVariantAgainDoesNotRestartIt() throws {
        let variant = SceneLook(try XCTUnwrap(EDMVariants.variants(for: .aurora).first))
        var seq = SceneSequencer(scene: .ambra, rate: 1)
        seq.request(.aurora, look: variant, beat: 10, now: 0, gridTrusted: true, rateOverride: 1)
        seq.advance(beat: 12, bpm: 140, now: 1, gridTrusted: true)
        let before = seq.render(beat: 12.3, energy: 0.7, now: 1.1)
        seq.request(.aurora, look: variant, beat: 12.3, now: 1.1, gridTrusted: true, rateOverride: 1)
        XCTAssertNil(seq.pendingScene)
        XCTAssertEqual(seq.render(beat: 12.3, energy: 0.7, now: 1.1), before)
    }

    /// `SIDECHAIN_VARIANT_TRACES=<file> swift test --filter EDMVariantsTests/testWriteTheRopeTraces` writes what
    /// the rope shows for every variant, sixteen steps a beat over sixteen beats: one line per variant,
    /// its name, then "r g b" for every step.
    func testWriteTheRopeTraces() throws {
        let path = ProcessInfo.processInfo.environment["SIDECHAIN_VARIANT_TRACES"] ?? ""
        try XCTSkipIf(path.isEmpty, "no file asked for")
        let lines = EDMVariants.all.map { scene in
            scene.name + "|" + trace(scene, beats: 16).map { String(format: "%.3f %.3f %.3f", $0.r, $0.g, $0.b) }.joined(separator: ",")
        }
        try (lines.joined(separator: "\n") + "\n").write(toFile: path, atomically: true, encoding: .utf8)
    }

    // MARK: The picker under a pad

    /// "Your own edit" is its own entry, listed only while the pad holds one, so the original look
    /// is always a separate choice and choosing the entry that is already ticked changes nothing.
    func testThePickerKeepsTheUsersOwnEditApartFromTheOriginalLook() {
        let drops = EDMVariants.variants(for: .respiro)
        let ids = drops.map { EDMVariants.Look.variant($0.id) }
        // Nothing saved: the original plays, and there is no entry for an edit.
        XCTAssertEqual(EDMVariants.current(drops, saved: nil), .original)
        XCTAssertEqual(EDMVariants.looks(drops, saved: nil), [.original] + ids)
        // A variant saved: it is the one that plays.
        XCTAssertEqual(EDMVariants.current(drops, saved: drops[2].id), .variant(drops[2].id))
        XCTAssertEqual(EDMVariants.looks(drops, saved: drops[2].id), [.original] + ids)
        // An edit of the user's: its own entry, between the original and the variants.
        let mine = UUID()
        XCTAssertEqual(EDMVariants.current(drops, saved: mine), .own)
        XCTAssertEqual(EDMVariants.looks(drops, saved: mine), [.original, .own] + ids)
        XCTAssertNotEqual(EDMVariants.current(drops, saved: mine), .original)
        // A variant of another pad saved here is not one of this pad's: it counts as an edit.
        let build = EDMVariants.variants(for: .aurora)[0].id
        XCTAssertEqual(EDMVariants.current(drops, saved: build), .own)
        // Every entry is listed once.
        for saved in [nil, drops[0].id, mine] {
            let looks = EDMVariants.looks(drops, saved: saved)
            XCTAssertEqual(Set(looks).count, looks.count)
            XCTAssertTrue(looks.contains(EDMVariants.current(drops, saved: saved)), "what plays is always in the list")
        }
    }

    // MARK: Saved files

    func testProgramsSavedBeforeAnyBeatExistedReadItAsOff() throws {
        // A program as custom-scenes.json held it before the option existed.
        let track = #"{"id":"13013800-0000-4000-8001-000000000001","stepsPerBeat":1,"lengthBeats":4,"steps":[1,0,1,0]}"#
        let old = #"{"version":1,"baseLevel":0,"tracks":[\#(track)]}"#
        let program = try JSONDecoder().decode(SceneProgram.self, from: Data(old.utf8))
        XCTAssertFalse(program.anyBeat)
        XCTAssertEqual(program.tracks.count, 1)
        XCTAssertFalse(SceneProgram().anyBeat)
        XCTAssertFalse(ClubSceneBank.scenes.contains { $0.program?.anyBeat == true }, "the factory scenes are as they were")

        var on = program
        on.anyBeat = true
        let back = try JSONDecoder().decode(SceneProgram.self, from: JSONEncoder().encode(on))
        XCTAssertTrue(back.anyBeat)
        XCTAssertEqual(back, on.sanitized)
        for odd in ["7", "\"yes\"", "null"] {
            let text = old.replacingOccurrences(of: "\"baseLevel\":0", with: "\"baseLevel\":0,\"anyBeat\":\(odd)")
            XCTAssertFalse(try JSONDecoder().decode(SceneProgram.self, from: Data(text.utf8)).anyBeat, odd)
        }
    }

    func testEveryVariantSurvivesTheScenesFile() throws {
        for scene in EDMVariants.all {
            let back = try JSONDecoder().decode(CustomScene.self, from: JSONEncoder().encode(scene))
            XCTAssertEqual(back, scene, scene.name)
        }
    }
}
