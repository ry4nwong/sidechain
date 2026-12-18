import XCTest
@testable import RaysOutput
@testable import RaysTempo
@testable import RaysCore
@testable import RaysEngine

/// Stillness on the 30 Hz path: while the listener hears nothing and "hold still" is on, the lights
/// ease to a still, dim glow in the scene's colour instead of flickering on a beat nobody hears.
final class StillnessEngineTests: XCTestCase {
    /// A tempo the test moves by hand (120 BPM, no Link peers).
    private final class ManualTempo: TempoSource {
        var beat = 0.0
        func capture() -> TempoSnapshot { TempoSnapshot(bpm: 120, beat: beat, phase: beat - 4 * (beat / 4).rounded(.down)) }
        func setTempo(_ bpm: Double) {}
        func setStartStopSync(_ enabled: Bool) {}
    }

    /// What the mirror sink was given, in order. `@unchecked Sendable`: `values` is only touched under
    /// `lock` (the sink runs on the engine queue, the test reads from its own thread).
    private final class Recorder: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [RGB8] = []

        func record(_ color: RGB8) { lock.withLock { values.append(color) } }
        var last: RGB8? { lock.withLock { values.last } }
    }

    private final class Rig {
        let engine: LightEngine
        let transport = FakeTransport()
        let clock = ManualClock()
        let tempo = ManualTempo()
        let recorder = Recorder()
        /// Frames run so far: the clock and the beat are derived from it, so two rigs stay in step.
        var frames = 0
        /// An Art-Net node answers (needed to arm the output and for setup tests).
        var node = false

        init(library: ProfileLibrary) {
            let clock = clock
            engine = LightEngine(
                tempo: tempo, transport: transport, interfaces: { [Fixture.lan] }, library: library, clock: { clock.now },
                runsTimer: false)
        }
    }

    private static let laserID = "ehaho.l2600-34ch"

    /// The bundled 34-channel L2600 profile, loaded once from `Profiles/`.
    private static let laser: FixtureProfile = {
        let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Profiles", isDirectory: true)
        return ProfileLibrary.loadProfiles(in: directory).profiles.first { $0.id == laserID }!
    }()

    private let library = ProfileLibrary(extra: [StillnessEngineTests.laser])
    private let ropeID = UUID()

    private let red = SceneRGB(r: 1, g: 0, b: 0)
    private let green = SceneRGB(r: 0, g: 1, b: 0)
    private let blue = SceneRGB(r: 0, g: 0, b: 1)
    private let orange = SceneRGB(r: 1, g: 0.5, b: 0)
    private let dark = SceneRGB(r: 0, g: 0, b: 0)

    /// One byte of DMX, the resolution of everything read back from a frame.
    private let byte = 1.0 / 255
    /// The glow as the lights show it: `stillLevel` rounded to a DMX byte.
    private let glow = (LightEngine.stillLevel * 255).rounded() / 255

    // MARK: Rigs and scenes

    /// One RGB light alone in its group, like the rope of the ready-made rig.
    private func ropePatch() -> Patch {
        let group = RigGroup(id: RopeRig.group, name: "Rope", shape: .strip, position: StagePoint(x: 0.5, y: 0.5))
        let rope = PatchedFixture(
            id: ropeID, label: "Rope", profileID: "generic.rgb3", universe: 0, address: RopeRig.address, group: RopeRig.group)
        var patch = Patch(fixtures: [rope], layout: RigLayout(groups: [group]))
        patch.setConfirmed(true, library: library)
        return patch
    }

    /// The classic three groups with their bars: RGB segments and warm COBs.
    private func barsPatch() -> Patch {
        var patch = VarytecRig.referenceRig(universe: 0)
        patch.setConfirmed(true, library: library)
        return patch
    }

    /// The laser in the classic centre group at address 1 and an RGB light on the left at 101.
    private func laserPatch() -> Patch {
        var patch = Patch(fixtures: [
            PatchedFixture(label: "Laser", profileID: Self.laserID, universe: 0, address: 1, role: .center),
            PatchedFixture(label: "Par", profileID: "generic.rgb3", universe: 0, address: 101, role: .left),
        ])
        patch.setConfirmed(true, library: library)
        return patch
    }

    /// A scene that keeps the groups of `target` at `color`, steady, at `level` of full.
    private func steady(_ color: SceneRGB, target: TrackTarget = .all, level: Double = 1) -> CustomScene {
        CustomScene(
            base: .pulse, colors: Array(repeating: color, count: 3),
            program: SceneProgram(tracks: [ProgramTrack(target: target, floor: level, peak: level)]))
    }

    /// A hit on every beat that is dark again before the next one; with `cycle` each hit takes the next
    /// of `colors`, with `warm` the COBs hit too.
    private func hits(_ colors: [SceneRGB], cycle: Bool = false, warm: Bool = false) -> CustomScene {
        let track = ProgramTrack(
            stepsPerBeat: 1, lengthBeats: 1, steps: [1], target: TrackTarget(warm: warm), attack: 0, hold: 0.1, release: 0.3,
            color: cycle ? .cycle : .first)
        return CustomScene(base: .pulse, colors: colors, warmth: 1, program: SceneProgram(tracks: [track]))
    }

    /// A started engine at master 1 with lights asked for, playing `scene` (nil: stopped), the rope
    /// mirrored into the recorder, and one frame already run.
    private func makeRig(patch: Patch? = nil, scene: CustomScene?, node: Bool = false) -> Rig {
        let rig = Rig(library: library)
        rig.node = node
        rig.engine.start()
        rig.engine.setPatch(patch ?? ropePatch())
        rig.engine.setMaster(1)
        if let scene { rig.engine.setScene(.pulse, look: scene, immediate: true) } else { rig.engine.stopNow() }
        if node {
            answerPoll(rig)
            rig.engine.setArmed(true)
        } else {
            rig.engine.setOutputRequested(true)
        }
        rig.engine.setMirror(fixture: ropeID) { [recorder = rig.recorder] in recorder.record($0) }
        rig.engine.stepForTesting()
        return rig
    }

    private func answerPoll(_ rig: Rig) {
        rig.engine.sync { rig.transport.receive?(Fixture.pollReply(), .init(192, 168, 1, 50)) }
    }

    /// Runs the next frame, a thirtieth of a second and a fifteenth of a beat later (120 BPM).
    @discardableResult
    private func frame(_ rig: Rig) -> EngineSnapshot {
        rig.frames += 1
        rig.clock.now = 1000 + Double(rig.frames) / LightEngine.frameRate
        rig.tempo.beat = Double(rig.frames) / 15
        if rig.node { answerPoll(rig) }
        var state = EngineSnapshot()
        rig.engine.onSnapshot = { state = $0 }
        rig.engine.stepForTesting()
        rig.engine.onSnapshot = nil
        return state
    }

    /// Runs `seconds` of frames and returns the last one.
    @discardableResult
    private func run(_ rig: Rig, seconds: TimeInterval) -> EngineSnapshot {
        var state = EngineSnapshot()
        for _ in 0..<Int((seconds * LightEngine.frameRate).rounded()) { state = frame(rig) }
        return state
    }

    /// Silence with "hold still" on, and the fade to the glow already over.
    private func holdStill(_ rig: Rig) {
        rig.engine.setStillInSilence(true)
        rig.engine.setSilence(true)
        run(rig, seconds: LightEngine.stillFadeIn)
    }

    /// The colour of the first RGB segment of fixture `index`.
    private func color(_ state: EngineSnapshot, _ index: Int = 0) -> LightColor {
        state.fixtures[index].rgb[0]
    }

    private func assertColor(
        _ actual: LightColor, _ r: Double, _ g: Double, _ b: Double, _ message: String = "", file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(actual.r, r, accuracy: 1.5 * byte, "red \(message)", file: file, line: line)
        XCTAssertEqual(actual.g, g, accuracy: 1.5 * byte, "green \(message)", file: file, line: line)
        XCTAssertEqual(actual.b, b, accuracy: 1.5 * byte, "blue \(message)", file: file, line: line)
    }

    private func assertDark(_ state: EngineSnapshot, _ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(state.fixtures.isEmpty, message, file: file, line: line)
        XCTAssertTrue(state.fixtures.allSatisfy(\.isDark), message, file: file, line: line)
    }

    // MARK: The decisions

    func testTheNumbersAreTheOnesAgreed() {
        XCTAssertEqual(LightEngine.stillFadeIn, 0.3)
        XCTAssertEqual(LightEngine.stillFadeOut, 0.08)
        XCTAssertEqual(LightEngine.stillLevel, 0.22)
    }

    // MARK: Off by default

    func testNothingChangesWhileTheSwitchIsOff() {
        let patch = barsPatch()
        let plain = makeRig(patch: patch, scene: hits([red, green, blue], cycle: true, warm: true))
        let silent = makeRig(patch: patch, scene: hits([red, green, blue], cycle: true, warm: true))
        silent.engine.setSilence(true)
        for n in 0..<45 {
            let state = frame(silent)
            XCTAssertEqual(state.fixtures, frame(plain).fixtures, "frame \(n): silence alone changes nothing")
            XCTAssertFalse(state.still)
        }
        // The switch without silence changes nothing either.
        silent.engine.setSilence(false)
        silent.engine.setStillInSilence(true)
        for n in 0..<45 {
            let state = frame(silent)
            XCTAssertEqual(state.fixtures, frame(plain).fixtures, "frame \(n): the switch alone changes nothing")
            XCTAssertFalse(state.still)
        }
    }

    // MARK: The still frame

    func testSilenceEasesToASteadyDimGlowInTheScenesHue() {
        let rig = makeRig(scene: hits([orange, orange, orange]))
        // The pattern moves: full on the beat, dark before the next one.
        var levels: [Double] = []
        for _ in 0..<40 { levels.append(color(frame(rig)).peak) }
        XCTAssertEqual(levels.max() ?? 0, 1, accuracy: byte)
        XCTAssertEqual(levels.last, 0, "the test goes silent between two hits, with the light dark")

        holdStill(rig)
        let first = frame(rig)
        assertColor(color(first), glow, glow / 2, 0, "the scene's orange, dim")
        for n in 0..<45 {
            XCTAssertEqual(frame(rig).fixtures, first.fixtures, "frame \(n): the same light on every beat")
        }
    }

    func testASceneThatKeepsTheLightsLowGlowsNoBrighterThanItPlays() {
        let rig = makeRig(scene: steady(blue, level: 0.1))
        assertColor(color(frame(rig)), 0, 0, 0.1, "the scene itself")
        run(rig, seconds: 1)
        holdStill(rig)
        assertColor(color(frame(rig)), 0, 0, 0.1, "the glow stays at the scene's own 10 %, under the usual glow")
    }

    func testTheCeilingOfTheGlowFollowsTheSceneOverAFewSeconds() {
        let rig = makeRig(scene: hits([blue, blue, blue]))
        run(rig, seconds: 2)
        // A much dimmer scene takes over: right away the room still remembers the bright one…
        rig.engine.setScene(.pulse, look: steady(blue, level: 0.1), immediate: true)
        run(rig, seconds: 30)
        // …and half a minute later only the dim one.
        holdStill(rig)
        assertColor(color(frame(rig)), 0, 0, 0.1)
    }

    func testABrightSceneStillGlowsAtTheUsualLevel() {
        let rig = makeRig(scene: hits([blue, blue, blue]))
        run(rig, seconds: 2)
        holdStill(rig)
        assertColor(color(frame(rig)), 0, 0, glow)
    }

    func testTheGlowKeepsOneHueWhileTheSceneChangesColour() {
        let rig = makeRig(scene: hits([red, green, blue], cycle: true))
        var hues = Set<[Bool]>()
        for _ in 0..<90 {
            let c = color(frame(rig))
            if c.peak > 0.5 { hues.insert([c.r > 0.5, c.g > 0.5, c.b > 0.5]) }
        }
        XCTAssertEqual(hues.count, 3, "the scene goes through its three colours")

        holdStill(rig)
        let first = frame(rig)
        XCTAssertEqual(color(first).peak, glow, accuracy: byte)
        for n in 0..<90 {
            XCTAssertEqual(frame(rig).fixtures, first.fixtures, "frame \(n): the hue of the moment the music stopped is held")
        }
    }

    func testTheStillFrameHasNoWhite() {
        let rig = makeRig(patch: barsPatch(), scene: hits([orange, orange, orange], warm: true))
        var white = 0.0
        for _ in 0..<30 { white = max(white, frame(rig).fixtures.flatMap(\.cob).max() ?? 0) }
        XCTAssertGreaterThan(white, 0.2, "the scene itself hits the COBs")

        holdStill(rig)
        let first = frame(rig)
        XCTAssertEqual(first.fixtures.count, 3)
        for fixture in first.fixtures {
            XCTAssertFalse(fixture.cob.isEmpty, "\(fixture.label) has COBs")
            XCTAssertTrue(fixture.cob.allSatisfy { $0 == 0 }, "\(fixture.label): no white in the glow")
            for segment in fixture.rgb {
                assertColor(segment, glow, glow / 2, 0, "\(fixture.label): every segment at the same dim orange")
                XCTAssertEqual(segment.w, 0)
            }
        }
        for n in 0..<30 { XCTAssertEqual(frame(rig).fixtures, first.fixtures, "frame \(n)") }
    }

    func testTheEaseTakesThreeTenthsOfASecondInAndUnderATenthOut() {
        let rig = makeRig(scene: steady(red))
        XCTAssertEqual(color(frame(rig)).r, 1)
        rig.engine.setStillInSilence(true)
        rig.engine.setSilence(true)
        var levels: [Double] = []
        for _ in 0..<9 { levels.append(color(frame(rig)).r) }
        XCTAssertEqual(levels, levels.sorted(by: >), "a fade, with no step back up")
        XCTAssertEqual(Set(levels).count, 9, "every frame of the 0.3 s is a step of the fade")
        XCTAssertGreaterThan(levels[0], 0.85, "not at once")
        XCTAssertEqual(levels[4], 1 - 5.0 / 9 * (1 - LightEngine.stillLevel), accuracy: 2 * byte, "linear in time")
        XCTAssertEqual(levels[8], glow, accuracy: byte, "there after 0.3 s")
        XCTAssertEqual(color(frame(rig)).r, glow, accuracy: byte)

        rig.engine.setSilence(false)
        let back = (0..<3).map { _ in color(frame(rig)).r }
        XCTAssertTrue(back[0] > glow && back[0] < 1, "the way back is a fade too: \(back)")
        XCTAssertEqual(back[2], 1, "the scene is back within a tenth of a second")
    }

    func testSoundBackRestoresThePatternWithinATenthOfASecond() {
        let patch = barsPatch()
        let scene = hits([red, green, blue], cycle: true, warm: true)
        let plain = makeRig(patch: patch, scene: scene)
        let rig = makeRig(patch: patch, scene: scene)
        run(plain, seconds: 1)
        run(rig, seconds: 1)

        rig.engine.setStillInSilence(true)
        rig.engine.setSilence(true)
        var differed = false
        for _ in 0..<60 where frame(rig).fixtures != frame(plain).fixtures { differed = true }
        XCTAssertTrue(differed, "the still rig left the pattern")

        rig.engine.setSilence(false)
        run(rig, seconds: 0.1)
        run(plain, seconds: 0.1)
        for n in 0..<60 {
            XCTAssertEqual(frame(rig).fixtures, frame(plain).fixtures, "frame \(n): the pattern where it would have been")
        }
    }

    func testTurningTheSwitchOffInSilenceGivesTheSceneBack() {
        let rig = makeRig(scene: steady(red))
        holdStill(rig)
        XCTAssertEqual(color(frame(rig)).r, glow, accuracy: byte)
        rig.engine.setStillInSilence(false)
        XCTAssertEqual(color(run(rig, seconds: 0.1)).r, 1, "scenes can be tried without music")
    }

    // MARK: Colour memory

    func testTheGlowTakesTheLastLitColourOfEachGroup() {
        // Left and right in red, the centre never lit: it takes the colour of the others.
        let rig = makeRig(patch: barsPatch(), scene: steady(red, target: .sides))
        let playing = run(rig, seconds: 0.5)
        let centre = playing.fixtures.first { $0.role == .center }
        XCTAssertEqual(centre?.isDark, true, "the scene leaves the centre dark")

        holdStill(rig)
        let still = frame(rig)
        for fixture in still.fixtures {
            for segment in fixture.rgb { assertColor(segment, glow, 0, 0, fixture.label) }
        }
    }

    func testWithoutAnyColourSeenTheStillFrameIsDark() {
        let rig = makeRig(patch: barsPatch(), scene: steady(dark))
        holdStill(rig)
        for _ in 0..<15 { assertDark(frame(rig), "no group ever had a colour") }
    }

    func testASceneStartedInSilenceGivesTheGlowItsColour() {
        // Listening before the first track: the pad pressed in silence must not leave the room dark.
        let rig = makeRig(scene: nil)
        holdStill(rig)
        assertDark(frame(rig), "stopped")
        rig.engine.setScene(.pulse, look: steady(green), immediate: true)
        let first = frame(rig)
        assertColor(color(first), 0, glow, 0, "the scene's green, dim")
        for n in 0..<30 { XCTAssertEqual(frame(rig).fixtures, first.fixtures, "frame \(n)") }
    }

    // MARK: Blackout, Stop and the masters still win

    func testBlackoutIsDarkWhileStill() {
        let rig = makeRig(scene: steady(red))
        holdStill(rig)
        XCTAssertEqual(color(frame(rig)).r, glow, accuracy: byte)
        rig.engine.setBlackout(true)
        XCTAssertEqual(rig.engine.sync { rig.recorder.last }, .black, "blackout renders at once")
        for _ in 0..<10 { assertDark(frame(rig), "blackout") }
        // Sound coming and going changes nothing under blackout.
        rig.engine.setSilence(false)
        for _ in 0..<10 { assertDark(frame(rig), "blackout, sound back") }
        rig.engine.setSilence(true)
        for _ in 0..<15 { assertDark(frame(rig), "blackout, silent again") }
        XCTAssertEqual(rig.recorder.last, .black)
        rig.engine.setBlackout(false)
        XCTAssertEqual(color(frame(rig)).r, glow, accuracy: byte)
    }

    func testStopIsDarkWhileStill() {
        let rig = makeRig(scene: steady(red))
        holdStill(rig)
        XCTAssertEqual(color(frame(rig)).r, glow, accuracy: byte)
        rig.engine.stop()
        for _ in 0..<45 { assertDark(frame(rig), "Stop leaves no glow, during its fade and after") }
        XCTAssertEqual(rig.recorder.last, .black)

        rig.engine.setScene(.pulse, look: steady(red), immediate: true)
        XCTAssertEqual(color(frame(rig)).r, glow, accuracy: byte, "a scene again: the glow again")
        rig.engine.stopNow()
        assertDark(frame(rig), "Stop at once")
    }

    func testSilenceAfterStopLightsNothing() {
        let rig = makeRig(scene: steady(red))
        run(rig, seconds: 0.2)
        rig.engine.stopNow()
        assertDark(frame(rig))
        rig.engine.setStillInSilence(true)
        rig.engine.setSilence(true)
        for _ in 0..<20 { assertDark(frame(rig), "the colour is remembered, but nothing plays") }
    }

    func testTheMastersAndTheGroupCommandsStillApply() {
        let rig = makeRig(scene: steady(red))
        holdStill(rig)
        rig.engine.setMaster(0.5)
        assertColor(color(frame(rig)), glow / 2, 0, 0, "half the master, half the glow")
        rig.engine.setMaster(0)
        assertDark(frame(rig), "master at zero")
        XCTAssertEqual(rig.recorder.last, .black)
        rig.engine.setMaster(1)

        rig.engine.setLevel(group: RopeRig.group, 0)
        assertDark(frame(rig), "group fader at zero")
        rig.engine.setLevel(group: RopeRig.group, 0.5)
        assertColor(color(frame(rig)), glow / 2, 0, 0, "group fader at half")
        rig.engine.setLevel(group: RopeRig.group, 1)
        rig.engine.setGroupMute(true, for: RopeRig.group)
        assertDark(frame(rig), "muted")
        rig.engine.setGroupMute(false, for: RopeRig.group)

        rig.engine.setGroupColor(LightColor(0, 0, 1), for: RopeRig.group)
        assertColor(color(frame(rig)), 0, 0, glow, "a colour override colours the glow")
        rig.engine.setGroupColor(nil, for: RopeRig.group)
        rig.engine.setGroupFlash(true, for: RopeRig.group)
        assertColor(color(frame(rig)), 1, 1, 1, "a flash is a flash")
        rig.engine.setGroupFlash(false, for: RopeRig.group)
        assertColor(color(frame(rig)), glow, 0, 0)
    }

    // MARK: Setup test and accent

    func testASetupTestIsUntouched() {
        let patch = barsPatch()
        let plain = makeRig(patch: patch, scene: steady(red), node: true)
        let rig = makeRig(patch: patch, scene: steady(red), node: true)
        holdStill(rig)
        run(plain, seconds: LightEngine.stillFadeIn)

        for target in [DiagnosticTarget.all, .segment(2), .cob(1)] {
            plain.engine.runDiagnostic(LightColor(0, 1, 0, 1), duration: 5, target: target)
            rig.engine.runDiagnostic(LightColor(0, 1, 0, 1), duration: 5, target: target)
            for n in 0..<5 {
                let state = frame(rig)
                XCTAssertTrue(state.isTesting)
                XCTAssertEqual(state.fixtures, frame(plain).fixtures, "\(target), frame \(n): the test frame as it always was")
                XCTAssertTrue(
                    state.fixtures.contains { $0.rgb.contains { $0.g == 1 } || $0.cob.contains(1) }, "\(target): at full, not at the glow")
            }
        }
        rig.engine.cancelDiagnostic()
        let after = frame(rig)
        XCTAssertFalse(after.isTesting)
        for segment in after.fixtures.flatMap(\.rgb) { assertColor(segment, glow, 0, 0, "back to the glow") }
    }

    func testTheAccentStillShows() {
        let patch = barsPatch()
        let plain = makeRig(patch: patch, scene: steady(red))
        let rig = makeRig(patch: patch, scene: steady(red))
        holdStill(rig)
        run(plain, seconds: LightEngine.stillFadeIn)
        XCTAssertTrue(frame(rig).fixtures.allSatisfy { $0.cob.allSatisfy { $0 == 0 } })
        frame(plain)

        plain.engine.setAccent(true)
        rig.engine.setAccent(true)
        let hit = frame(rig), reference = frame(plain)
        XCTAssertTrue(hit.accentActive)
        XCTAssertEqual(hit.fixtures.map(\.cob), reference.fixtures.map(\.cob), "the same hit as with music")
        XCTAssertTrue(hit.fixtures.allSatisfy { $0.cob.allSatisfy { $0 > 0.2 } }, "every COB hits")
        for segment in hit.fixtures.flatMap(\.rgb) { assertColor(segment, glow, 0, 0, "the colour stays at the glow") }

        rig.engine.setAccent(false)
        let released = run(rig, seconds: 0.2)
        XCTAssertTrue(released.fixtures.allSatisfy { $0.cob.allSatisfy { $0 == 0 } }, "and it lets go")
    }

    // MARK: Laser

    /// Channel 1 of the L2600 is its on/off: 225 lit, 0 dark.
    private func laserBytes(_ state: EngineSnapshot) -> [UInt8] {
        state.fixtures.first { $0.profileID == Self.laserID }?.channels ?? []
    }

    func testALaserLookIsNotLitWhileStill() {
        for gate in [LaserGate.always, .followScene] {
            let rig = makeRig(patch: laserPatch(), scene: steady(red))
            rig.engine.setLaserLook(LaserLook(name: "Test", gate: gate, controls: [4: .fixed(12)]))
            XCTAssertEqual(laserBytes(frame(rig)).first, 225, "\(gate): lit while the scene plays")

            rig.engine.setStillInSilence(true)
            rig.engine.setSilence(true)
            var gates: [UInt8] = []
            for _ in 0..<9 { gates.append(laserBytes(frame(rig)).first ?? 255) }
            XCTAssertEqual(gates, [225, 225, 225, 225, 0, 0, 0, 0, 0], "\(gate): dark from half way into the fade")
            let still = laserBytes(frame(rig))
            XCTAssertEqual(still[0], 0, "\(gate): dark while still")
            XCTAssertEqual(still[3], 12, "the other channels hold their values")

            rig.engine.setSilence(false)
            XCTAssertEqual(laserBytes(run(rig, seconds: 0.1)).first, 225, "\(gate): lit again with the sound")
        }
    }

    func testALookThatFollowsTheSceneIsNotLitByTheGlow() {
        // A scene that is dark between its hits, and silence that begins in one of those dark moments.
        let rig = makeRig(patch: laserPatch(), scene: hits([red, red, red]))
        rig.engine.setLaserLook(LaserLook(name: "Follow", gate: .followScene, controls: [4: .fixed(12)]))
        var lit: [UInt8] = []
        for _ in 0..<7 { lit.append(laserBytes(frame(rig)).first ?? 255) }
        XCTAssertTrue(lit.contains(225), "the look is lit on the hit")
        XCTAssertEqual(lit.last, 0, "and dark with the scene, where the silence begins")

        rig.engine.setStillInSilence(true)
        rig.engine.setSilence(true)
        var gates: [UInt8] = []
        for _ in 0..<12 { gates.append(laserBytes(frame(rig)).first ?? 255) }
        XCTAssertEqual(gates, Array(repeating: 0, count: 12), "the glow fading in does not open the laser")
    }

    func testTheBenchAndASetupTestStillDriveTheLaser() {
        let rig = makeRig(patch: laserPatch(), scene: steady(red), node: true)
        rig.engine.setLaserLook(LaserLook(name: "Test", gate: .always, controls: [4: .fixed(12)]))
        holdStill(rig)
        XCTAssertEqual(laserBytes(frame(rig)).first, 0)

        var bench = [UInt8](repeating: 0, count: 34)
        bench[0] = 225
        bench[3] = 77
        rig.engine.setLaserBench(bench)
        XCTAssertEqual(laserBytes(frame(rig)), bench, "the bench is a tool: it lights in silence")
        rig.engine.setLaserBench(nil)
        XCTAssertEqual(laserBytes(frame(rig)).first, 0)

        rig.engine.runDiagnostic(LightColor(0, 1, 0), duration: 5, target: .all)
        XCTAssertEqual(laserBytes(frame(rig)).first, 225, "testing every light tests the laser")
        rig.engine.cancelDiagnostic()
        XCTAssertEqual(laserBytes(frame(rig)).first, 0)

        rig.engine.setBlackout(true)
        XCTAssertEqual(laserBytes(frame(rig)), [UInt8](repeating: 0, count: 34), "blackout zeroes every channel")
    }

    // MARK: Mirror and snapshot

    func testTheMirrorReceivesTheStillColour() {
        let rig = makeRig(scene: steady(orange))
        frame(rig)
        XCTAssertEqual(rig.recorder.last, RGB8(r: 255, g: 128, b: 0))
        holdStill(rig)
        for _ in 0..<10 {
            frame(rig)
            XCTAssertEqual(rig.recorder.last, RGB8(r: 56, g: 28, b: 0), "22 % of the scene's orange")
        }
        rig.engine.setSilence(false)
        run(rig, seconds: 0.1)
        XCTAssertEqual(rig.recorder.last, RGB8(r: 255, g: 128, b: 0))
    }

    func testTheSnapshotSaysStillWhenSilenceAndTheSwitchAreBothOn() {
        let rig = makeRig(scene: steady(red))
        XCTAssertFalse(EngineSnapshot().still)
        XCTAssertFalse(frame(rig).still)
        rig.engine.setSilence(true)
        XCTAssertFalse(frame(rig).still, "silence alone")
        rig.engine.setStillInSilence(true)
        XCTAssertTrue(frame(rig).still, "at once, before the fade is over")
        rig.engine.setSilence(false)
        XCTAssertFalse(frame(rig).still)
        rig.engine.setSilence(true)
        XCTAssertTrue(frame(rig).still)
        rig.engine.setStillInSilence(false)
        XCTAssertFalse(frame(rig).still)

        // It reaches the controls: the app says "Still" from it.
        var a = EngineSnapshot(), b = EngineSnapshot()
        a.still = false
        b.still = true
        XCTAssertNotEqual(a.controlState, b.controlState)
    }
}
