import XCTest
@testable import SidechainCore

/// The simple scene: one track on every light, a bar of sixteen steps and a feel.
final class SimpleSceneTests: XCTestCase {
    private let white = [SceneRGB(r: 1, g: 1, b: 1), SceneRGB(r: 1, g: 1, b: 1), SceneRGB(r: 1, g: 1, b: 1)]

    /// A scene in three whites, so the level of a light is its red channel.
    private func scene(_ rhythm: SceneRhythm, _ feel: SceneFeel) -> CustomScene {
        var scene = CustomScene(colors: white)
        scene.setSimple(SimpleScene(rhythm: rhythm, feel: feel))
        return scene
    }

    /// The level of the first light at `beat`.
    private func level(_ scene: CustomScene, at beat: Double) -> Double {
        let frame = SceneLook(scene).render(scene.base, SceneContext(beat: beat, phrase: beat, energy: 0.7))
        return frame.groups[0].light.rgb[0].r
    }

    /// Levels over two bars, a hundredth of a beat apart, once the first bar has played.
    private func levels(_ scene: CustomScene) -> [Double] {
        stride(from: 8.0, to: 16.0, by: 0.01).map { level(scene, at: $0) }
    }

    // MARK: Rhythms

    func testEveryRhythmIsOneBarOfSixteenStepsAndNoTwoAreTheSame() {
        for rhythm in SceneRhythm.allCases {
            XCTAssertEqual(rhythm.steps.count, 16, rhythm.rawValue)
            XCTAssertTrue(rhythm.steps.allSatisfy { $0 == 0 || $0 == 1 }, rhythm.rawValue)
            XCTAssertFalse(rhythm.title.isEmpty)
            XCTAssertFalse(rhythm.hint.isEmpty)
        }
        XCTAssertEqual(Set(SceneRhythm.allCases.map(\.steps)).count, SceneRhythm.allCases.count)
        XCTAssertEqual(SceneRhythm.everyBeat.steps.indices.filter { SceneRhythm.everyBeat.steps[$0] > 0 }, [0, 4, 8, 12])
        XCTAssertEqual(SceneRhythm.halfTime.steps.indices.filter { SceneRhythm.halfTime.steps[$0] > 0 }, [0, 8])
        XCTAssertEqual(SceneRhythm.threeThreeTwo.steps.indices.filter { SceneRhythm.threeThreeTwo.steps[$0] > 0 }, [0, 6, 12])
    }

    func testTheGapIsTheLongestWaitBetweenTwoHitsAroundTheBar() {
        XCTAssertEqual(SimpleScene(rhythm: .everyBeat).gap, 1)
        XCTAssertEqual(SimpleScene(rhythm: .halfTime).gap, 2)
        XCTAssertEqual(SimpleScene(rhythm: .offbeats).gap, 1)
        XCTAssertEqual(SimpleScene(rhythm: .eighths).gap, 0.5)
        XCTAssertEqual(SimpleScene(rhythm: .threeThreeTwo).gap, 1.5)
        XCTAssertEqual(SimpleScene(rhythm: .everyBar).gap, 4)
        XCTAssertEqual(SimpleScene(steps: [], feel: .punch).gap, 4, "no hits: the whole bar")
        XCTAssertEqual(SimpleScene(steps: [1, 1], feel: .punch).gap, 3.75, "round the end of the bar")
    }

    func testStepsAreAlwaysSixteenCleanLevels() {
        let simple = SimpleScene(steps: [2, -1, .nan, 0.5] + Array(repeating: 1, count: 40), feel: .pulse)
        XCTAssertEqual(simple.steps.count, 16)
        XCTAssertEqual(Array(simple.steps.prefix(4)), [1, 0, 0, 0.5])
    }

    func testAStepCyclesFullSoftOff() {
        var simple = SimpleScene(steps: [], feel: .punch)
        simple.cycleStep(3)
        XCTAssertEqual(simple.steps[3], 1)
        simple.cycleStep(3)
        XCTAssertEqual(simple.steps[3], 0.5)
        simple.cycleStep(3)
        XCTAssertEqual(simple.steps[3], 0)
        simple.cycleStep(99)
        XCTAssertEqual(simple.steps, Array(repeating: 0, count: 16))
    }

    // MARK: The scene it makes

    func testASimpleSceneIsOneTrackOnEveryLightThatReadsRightOnAnyBeat() throws {
        let made = scene(.halfTime, .punch)
        let program = try XCTUnwrap(made.program)
        XCTAssertEqual(program.baseLevel, 0)
        XCTAssertTrue(program.anyBeat)
        XCTAssertEqual(program.tracks.count, 1)
        let track = program.tracks[0]
        XCTAssertEqual(track.target, .all)
        XCTAssertEqual(track.color, .cycle)
        XCTAssertEqual(track.motion, .together)
        XCTAssertEqual(track.blend, .max)
        XCTAssertFalse(track.softFollowsEnergy)
        XCTAssertEqual(track.peak, 1)
        XCTAssertEqual(track.steps, SceneRhythm.halfTime.steps)
        XCTAssertEqual(made.colors, white, "the colors are the scene's own")
    }

    func testEveryRhythmAndFeelIsReadBackAlsoAfterSavingAndLoading() throws {
        for rhythm in SceneRhythm.allCases {
            for feel in SceneFeel.allCases {
                let made = scene(rhythm, feel)
                XCTAssertEqual(made.simple, SimpleScene(rhythm: rhythm, feel: feel), "\(rhythm) \(feel)")
                XCTAssertEqual(made.simple?.rhythm, rhythm)
                XCTAssertEqual(made.sanitized.simple, made.simple, "sanitizing changes nothing")
                let loaded = try CustomSceneDocument.decode(CustomSceneDocument.encode([made]))
                XCTAssertEqual(loaded.first?.simple, made.simple, "\(rhythm) \(feel) from the file")
            }
        }
    }

    func testADrawnRhythmIsSimpleWithoutAName() {
        var made = scene(.everyBeat, .pulse)
        made.cycleSimpleStep(2)
        XCTAssertNotNil(made.simple)
        XCTAssertNil(made.simple?.rhythm)
        XCTAssertEqual(made.simple?.steps[2], 1)
        XCTAssertEqual(made.simple?.feel, .pulse)
    }

    // MARK: What is not simple

    func testTheFactoryScenesAndTheirVariantsAreNotSimple() {
        for factory in ClubSceneBank.scenes + EDMVariants.all + HouseSceneBank.scenes {
            XCTAssertNil(factory.simple, factory.name)
        }
        XCTAssertNil(CustomScene().simple, "a House choreography without tracks")
    }

    func testATrackChangedInTheFullEditorIsNotSimpleButARenamedOneIs() {
        var changed = scene(.everyBeat, .punch)
        changed.program?.tracks[0].attack = 0.5
        XCTAssertNil(changed.simple)

        var aimed = scene(.everyBeat, .punch)
        aimed.program?.tracks[0].target = .centerOnly
        XCTAssertNil(aimed.simple)

        var two = scene(.everyBeat, .punch)
        two.program?.tracks.append(.template(.hat))
        XCTAssertNil(two.simple)

        var under = scene(.everyBeat, .punch)
        under.program?.baseLevel = 0.5
        XCTAssertNil(under.simple, "a House choreography under the track")

        var renamed = scene(.everyBeat, .punch)
        renamed.program?.tracks[0].name = "Kick"
        renamed.program?.tracks[0].sound = .kick
        XCTAssertEqual(renamed.simple, SimpleScene(rhythm: .everyBeat, feel: .punch))
    }

    // MARK: Editing

    func testChoosingARhythmOrAFeelMakesAnySceneSimpleAndKeepsItsColorsAndName() {
        var drop = ClubSceneBank.scene(for: .respiro)
        let colors = drop.colors, name = drop.name, id = drop.id
        drop.setRhythm(.halfTime)
        XCTAssertEqual(drop.simple, SimpleScene(rhythm: .halfTime, feel: .punch), "a punch to start with")
        XCTAssertEqual(drop.program?.tracks.count, 1)
        XCTAssertEqual(drop.colors, colors)
        XCTAssertEqual(drop.name, name)
        XCTAssertEqual(drop.id, id)
        XCTAssertEqual(drop.presetSlot, .respiro, "still the pad's scene")

        var build = ClubSceneBank.scene(for: .aurora)
        build.setFeel(.swell)
        XCTAssertEqual(build.simple, SimpleScene(rhythm: .everyBeat, feel: .swell), "every beat to start with")
    }

    func testASimpleSceneKeepsItsTrackWhileItIsEdited() throws {
        var made = scene(.everyBeat, .punch)
        made.program?.tracks[0].name = "Kick"
        let id = try XCTUnwrap(made.program?.tracks[0].id)
        made.setFeel(.pulse)
        made.setRhythm(.offbeats)
        made.cycleSimpleStep(0)
        XCTAssertEqual(made.program?.tracks[0].id, id)
        XCTAssertEqual(made.program?.tracks[0].name, "Kick")
        XCTAssertEqual(made.simple?.feel, .pulse)
    }

    func testAStepClickFitsTheEnvelopeToTheNewRhythm() {
        var made = scene(.everyBar, .punch)
        made.cycleSimpleStep(8)
        XCTAssertEqual(made.simple?.rhythm, .halfTime)
        XCTAssertEqual(made.program?.tracks[0].release, scene(.halfTime, .punch).program?.tracks[0].release)
    }

    func testAStepClickDoesNothingToASceneThatIsNotSimple() {
        var drop = ClubSceneBank.scene(for: .respiro)
        let before = drop
        drop.cycleSimpleStep(0)
        XCTAssertEqual(drop, before)
    }

    func testANewSceneStartsSimple() {
        XCTAssertEqual(CustomScene.simpleStart.simple, SimpleScene(rhythm: .everyBeat, feel: .punch))
        XCTAssertEqual(CustomScene.simpleStart.sanitized.simple, SimpleScene())
    }

    func testACardSaysHowTheScenePlays() {
        XCTAssertEqual(scene(.halfTime, .swell).summary, "Half-time · Swell")
        var drawn = scene(.everyBeat, .punch)
        drawn.cycleSimpleStep(2)
        XCTAssertEqual(drawn.summary, "Own rhythm · Punch")
        XCTAssertEqual(ClubSceneBank.scene(for: .respiro).summary, "4 tracks")
        var one = scene(.everyBeat, .punch)
        one.program?.tracks[0].attack = 0.5
        XCTAssertEqual(one.summary, "1 track", "one track, changed in the full editor")
        XCTAssertEqual(CustomScene(base: .sunset).summary, SceneID.sunset.title, "a House movement without tracks")
    }

    // MARK: How the feels look

    func testPunchAndPulseHitFullAndAreNeverDarkBetweenTwoHits() {
        for rhythm in SceneRhythm.allCases {
            let punch = levels(scene(rhythm, .punch)), pulse = levels(scene(rhythm, .pulse))
            XCTAssertEqual(punch.max() ?? 0, 1, accuracy: 0.001, "\(rhythm)")
            XCTAssertEqual(pulse.max() ?? 0, 1, accuracy: 0.001, "\(rhythm)")
            XCTAssertGreaterThanOrEqual(punch.min() ?? 0, SceneFeel.punchTail - 0.02, "punch on \(rhythm)")
            XCTAssertGreaterThanOrEqual(pulse.min() ?? 0, SceneFeel.pulseTail - 0.02, "pulse on \(rhythm)")
            XCTAssertLessThan(punch.min() ?? 1, 0.5, "a punch comes well down on \(rhythm)")
        }
    }

    func testASoftHitStillLeavesTheLightOn() {
        var made = scene(.everyBeat, .punch)
        made.cycleSimpleStep(4)  // beat 2: full → soft
        XCTAssertEqual(made.simple?.steps[4], 0.5)
        XCTAssertGreaterThanOrEqual(levels(made).min() ?? 0, SceneFeel.punchTail - 0.02)
    }

    func testSwellBreathesAboveItsFloorAndSteadyNeverMoves() {
        for rhythm in SceneRhythm.allCases {
            let swell = levels(scene(rhythm, .swell))
            XCTAssertEqual(swell.max() ?? 0, 1, accuracy: 0.001, "\(rhythm)")
            XCTAssertEqual(swell.min() ?? 0, SceneFeel.swellFloor, accuracy: 0.03, "\(rhythm)")
            let steady = levels(scene(rhythm, .steady))
            XCTAssertEqual(steady.min() ?? 0, 1, accuracy: 0.001, "steady on \(rhythm)")
        }
    }

    func testSteadyChangesColorOnEachHit() {
        var made = scene(.everyBeat, .steady)
        made.colors = [SceneRGB(r: 1, g: 0, b: 0), SceneRGB(r: 0, g: 1, b: 0), SceneRGB(r: 0, g: 0, b: 1)]
        func color(_ beat: Double) -> LightColor {
            SceneLook(made).render(made.base, SceneContext(beat: beat, phrase: beat, energy: 0.7)).groups[0].light.rgb[0]
        }
        // Hits 0, 1, 2 of the pattern take colors 1, 2, 3; hit 3 takes color 1 again (four hits a bar,
        // three colors).
        let first = color(12.5), second = color(13.5), third = color(14.5)
        XCTAssertNotEqual(first, second)
        XCTAssertNotEqual(second, third)
        for c in [first, second, third] { XCTAssertEqual(max(c.r, c.g, c.b), 1, accuracy: 0.001) }
    }
}
