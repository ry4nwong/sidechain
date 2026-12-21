import XCTest
@testable import RaysOutput
@testable import RaysTempo
@testable import RaysCore
@testable import RaysControl
@testable import RaysEngine

/// The bundled 34-channel L2600 profile, loaded once from `Profiles/`.
private enum LaserFixture {
    static let profileID = "ehaho.l2600-34ch"

    static let profile: FixtureProfile = {
        let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Profiles", isDirectory: true)
        return ProfileLibrary.loadProfiles(in: directory).profiles.first { $0.id == profileID }!
    }()

    static let library = ProfileLibrary(extra: [profile])
    static let calm = LaserLook.starters[0], groove = LaserLook.starters[1], drop = LaserLook.starters[2]
}

/// The laser on the 30 Hz path: control bytes rendered from the look each frame, the gate, the bench
/// override, the preview bytes and the frame of a group that holds only a laser.
final class LaserEngineTests: XCTestCase {
    /// A tempo the test moves by hand (120 BPM, no Link peers).
    private final class ManualTempo: TempoSource {
        var beat = 0.0
        func capture() -> TempoSnapshot { TempoSnapshot(bpm: 120, beat: beat, phase: beat - 4 * (beat / 4).rounded(.down)) }
        func setTempo(_ bpm: Double) {}
        func setStartStopSync(_ enabled: Bool) {}
    }

    private struct Rig {
        var engine: LightEngine
        var transport: FakeTransport
        var clock: ManualClock
        var tempo: ManualTempo
    }

    private let library = LaserFixture.library
    private let laserGroup = RigGroupID("laser")

    /// The laser in the classic centre group at address 1 and an RGB light on the left at 101.
    private func classicPatch() -> Patch {
        var patch = Patch(fixtures: [
            PatchedFixture(label: "Laser", profileID: LaserFixture.profileID, universe: 0, address: 1, role: .center),
            PatchedFixture(label: "Par", profileID: "generic.rgb3", universe: 0, address: 101, role: .left),
        ])
        patch.setConfirmed(true, library: library)
        return patch
    }

    /// Only the laser, alone in its own centred group (what the "Laser only" rig of the app patches).
    private func laserOnlyPatch() -> Patch {
        let group = RigGroup(id: laserGroup, name: "Laser", shape: .laser, position: StagePoint(x: 0.5, y: 0.5))
        var patch = Patch(
            fixtures: [PatchedFixture(label: "Laser", profileID: LaserFixture.profileID, universe: 0, address: 1, group: laserGroup)],
            layout: RigLayout(groups: [group]))
        patch.setConfirmed(true, library: library)
        return patch
    }

    /// A scene that keeps every group at `color`, steady.
    private func steady(_ color: SceneRGB, base: SceneID = .pulse) -> CustomScene {
        CustomScene(
            base: base, colors: Array(repeating: color, count: 3),
            program: SceneProgram(tracks: [ProgramTrack(target: .all, floor: 1, peak: 1)]))
    }

    private let red = SceneRGB(r: 1, g: 0, b: 0)
    private let green = SceneRGB(r: 0, g: 1, b: 0)
    private let dark = SceneRGB(r: 0, g: 0, b: 0)

    /// A started, armed engine at master 1 with `patch`, playing `scene` (nil: the plain Pulse scene).
    private func makeRig(patch: Patch? = nil, scene: CustomScene? = nil, playing: Bool = true) -> Rig {
        let transport = FakeTransport()
        let clock = ManualClock()
        let tempo = ManualTempo()
        let engine = LightEngine(
            tempo: tempo, transport: transport, interfaces: { [Fixture.lan] }, library: library, clock: { clock.now },
            runsTimer: false)
        engine.start()
        engine.setPatch(patch ?? classicPatch())
        engine.setMaster(1)
        engine.sync { transport.receive?(Fixture.pollReply(), .init(192, 168, 1, 50)) }
        if playing { engine.setScene(.pulse, look: scene ?? steady(red), immediate: true) } else { engine.stopNow() }
        engine.setArmed(true)
        return Rig(engine: engine, transport: transport, clock: clock, tempo: tempo)
    }

    private func snapshot(_ rig: Rig) -> EngineSnapshot {
        var state = EngineSnapshot()
        rig.engine.onSnapshot = { state = $0 }
        rig.engine.stepForTesting()
        rig.engine.onSnapshot = nil
        return state
    }

    /// Runs one frame and returns the laser's 34 bytes from the Art-Net packet that frame sent.
    private func wire(_ rig: Rig, file: StaticString = #filePath, line: UInt = #line) -> [UInt8] {
        let before = rig.engine.sync { rig.transport.dmxPackets.count }
        rig.engine.stepForTesting()
        let packets = rig.engine.sync { Array(rig.transport.dmxPackets.dropFirst(before)) }
        guard let packet = packets.last else {
            XCTFail("the frame sent no DMX", file: file, line: line)
            return [UInt8](repeating: 255, count: LaserFixture.profile.footprint)
        }
        return Array(packet.bytes.suffix(ArtNet.dmxSlots).prefix(LaserFixture.profile.footprint))
    }

    /// Moves the music and the clock together (120 BPM: half a second per beat).
    private func advance(_ rig: Rig, beats: Double) {
        rig.tempo.beat += beats
        wait(rig, seconds: beats * 0.5)
    }

    /// Lets time pass; the node answers a poll again, so it never goes stale during a long test.
    private func wait(_ rig: Rig, seconds: TimeInterval) {
        rig.clock.now += seconds
        rig.engine.sync { rig.transport.receive?(Fixture.pollReply(), .init(192, 168, 1, 50)) }
    }

    private func look(_ controls: [Int: ControlSetting], gate: LaserGate = .always) -> LaserLook {
        LaserLook(name: "Test", gate: gate, controls: controls)
    }

    // MARK: Looks on the frame

    func testWithoutALookThePatchedLaserSendsItsProfileDefaults() {
        let rig = makeRig()
        XCTAssertEqual(wire(rig), LaserFixture.profile.channels.map(\.value))
        XCTAssertNil(snapshot(rig).laserLookID)
    }

    func testStepsAdvanceWithTheBeat() {
        let rig = makeRig()
        rig.engine.setLaserLook(look([4: .steps(values: [10, 20, 30, 40], everyBeats: 1)]))
        XCTAssertEqual(wire(rig)[3], 10)
        advance(rig, beats: 1)
        XCTAssertEqual(wire(rig)[3], 20)
        advance(rig, beats: 1.5)
        XCTAssertEqual(wire(rig)[3], 30)
        // The frame is rendered 40 ms ahead of the beat (0.08 beats at 120 BPM), like the lights.
        advance(rig, beats: 1.45)
        XCTAssertEqual(wire(rig)[3], 10, "beat 3.95 plus the output lead is already in the next step")
        advance(rig, beats: 1)
        XCTAssertEqual(wire(rig)[3], 20)
    }

    func testEnergyDrivesAControlThroughTheSmoothedEnergy() {
        let rig = makeRig()
        rig.engine.setLaserLook(look([6: .energy(low: 100, high: 200)]))
        XCTAssertEqual(wire(rig)[5], 150, "the engine starts at Energy 0.5")
        rig.engine.setEnergy(1)
        wait(rig, seconds: 0.1)
        let rising = wire(rig)[5]
        XCTAssertTrue(rising > 150 && rising < 200, "smoothed, not jumping: \(rising)")
        wait(rig, seconds: 8)
        XCTAssertEqual(wire(rig)[5], 200)
        rig.engine.setEnergy(0)
        wait(rig, seconds: 8)
        XCTAssertEqual(wire(rig)[5], 100)
    }

    func testSnapshotReportsTheLook() {
        let rig = makeRig()
        rig.engine.setLaserLook(LaserFixture.drop)
        XCTAssertEqual(snapshot(rig).laserLookID, LaserFixture.drop.id)
        rig.engine.setLaserLook(nil)
        XCTAssertNil(snapshot(rig).laserLookID)
    }

    func testANewLookWaitsForAQueuedSceneToStart() {
        // A trusted grid: the next pad starts on the next beat, and the laser changes with it.
        let rig = makeRig()
        rig.engine.setExternalBeatGrid(true)
        rig.engine.setLaserLook(look([4: .fixed(11)]))
        rig.tempo.beat = 8.2
        XCTAssertEqual(wire(rig)[3], 11)

        rig.engine.setScene(.chase, look: steady(green, base: .chase), immediate: false)
        rig.engine.setLaserLook(look([4: .fixed(99)]))
        let queued = snapshot(rig)
        XCTAssertEqual(queued.pendingScene, .chase)
        XCTAssertEqual(wire(rig)[3], 11, "the look of the pad still playing")
        advance(rig, beats: 1)
        XCTAssertEqual(wire(rig)[3], 99, "the new look starts with its pad")

        // Without anything queued a look is used at once (live edits from the bench).
        rig.engine.setLaserLook(look([4: .fixed(42)]))
        XCTAssertEqual(wire(rig)[3], 42)
    }

    // MARK: Gate

    func testGateClosesWhenStoppedAtMasterZeroAtGroupZeroAndInBlackout() {
        let rig = makeRig()
        rig.engine.setLaserLook(look([4: .fixed(12)]))
        var bytes = wire(rig)
        XCTAssertEqual(bytes[0], 225, "layer A on while the show plays")
        XCTAssertEqual(bytes[17], 0, "layer B stays off")
        XCTAssertEqual(bytes[3], 12)

        rig.engine.setMaster(0)
        bytes = wire(rig)
        XCTAssertEqual(bytes[0], 0, "master 0 switches the laser off")
        XCTAssertEqual(bytes[3], 12, "the other channels may hold their values")
        rig.engine.setMaster(1)
        XCTAssertEqual(wire(rig)[0], 225)

        rig.engine.setLevel(group: .center, 0)
        XCTAssertEqual(wire(rig)[0], 0, "the group fader at 0 switches the laser off")
        rig.engine.setLevel(group: .center, 1)
        rig.engine.setGroupMute(true, for: .center)
        XCTAssertEqual(wire(rig)[0], 0, "so does muting the group")
        rig.engine.setGroupMute(false, for: .center)
        XCTAssertEqual(wire(rig)[0], 225)

        rig.engine.setBlackout(true)
        XCTAssertEqual(wire(rig), [UInt8](repeating: 0, count: 34), "blackout zeroes every channel")
        rig.engine.setBlackout(false)
        XCTAssertEqual(wire(rig)[0], 225)

        rig.engine.stop()
        bytes = wire(rig)
        XCTAssertEqual(bytes[0], 0, "Stop closes the laser at once, without waiting for the fade")
        XCTAssertEqual(bytes[3], 12)
        advance(rig, beats: 8)
        XCTAssertEqual(wire(rig)[0], 0)

        rig.engine.setScene(.pulse, look: steady(red), immediate: false)
        XCTAssertEqual(wire(rig)[0], 225, "a new scene opens it again")
        rig.engine.stopNow()
        XCTAssertEqual(wire(rig)[0], 0)
    }

    func testFollowSceneNeedsALitGroupAndAlwaysDoesNot() {
        let rig = makeRig(scene: steady(dark))
        rig.engine.setLaserLook(look([4: .fixed(12)], gate: .followScene))
        XCTAssertEqual(wire(rig)[0], 0, "the scene leaves the laser's group dark")
        rig.engine.setLaserLook(look([4: .fixed(12)], gate: .always))
        XCTAssertEqual(wire(rig)[0], 225, "always: on whenever the show plays")
        rig.engine.setLaserLook(look([4: .fixed(12)], gate: .off))
        XCTAssertEqual(wire(rig)[0], 0)

        rig.engine.setScene(.pulse, look: steady(red), immediate: true)
        rig.engine.setLaserLook(look([4: .fixed(12)], gate: .followScene))
        XCTAssertEqual(wire(rig)[0], 225, "lit by the scene")
        rig.engine.setLaserLook(look([4: .fixed(12)], gate: .off))
        XCTAssertEqual(wire(rig)[0], 0, "a look with the gate off never lights")
    }

    func testFollowSceneFollowsTheHitsOfTheScene() {
        // One hit per bar on every light: the laser opens on the hit and closes between hits.
        let track = ProgramTrack(
            stepsPerBeat: 1, lengthBeats: 4, steps: [1, 0, 0, 0], target: .all, attack: 0, hold: 0.5, release: 0.1)
        let scene = CustomScene(base: .pulse, colors: [red, red, red], program: SceneProgram(tracks: [track]))
        let rig = makeRig(scene: scene)
        rig.engine.setLaserLook(look([:], gate: .followScene))
        var gates: [UInt8] = []
        for _ in 0..<8 {
            gates.append(wire(rig)[0])
            advance(rig, beats: 1)
        }
        XCTAssertEqual(gates, [225, 0, 0, 0, 225, 0, 0, 0])
    }

    // MARK: Bench override

    func testBenchOverrideWinsLightsWhileStoppedAndObeysBlackoutAndTheScale() {
        let rig = makeRig()
        rig.engine.setLaserLook(look([4: .fixed(12)]))
        var bench = [UInt8](repeating: 0, count: 34)
        bench[0] = 225
        bench[3] = 77
        bench[11] = 40
        rig.engine.setLaserBench(bench)
        XCTAssertEqual(wire(rig), bench, "the bench bytes replace the look's")

        rig.engine.stop()
        advance(rig, beats: 8)
        XCTAssertEqual(wire(rig), bench, "the bench lights with the show stopped")

        rig.engine.setMaster(0)
        var bytes = wire(rig)
        XCTAssertEqual(bytes[0], 0, "master 0 still closes the gate")
        XCTAssertEqual(bytes[3], 77)
        rig.engine.setMaster(1)

        rig.engine.setBlackout(true)
        XCTAssertEqual(wire(rig), [UInt8](repeating: 0, count: 34), "blackout wins over the bench")
        rig.engine.setBlackout(false)
        XCTAssertEqual(wire(rig), bench)

        // A short list leaves the remaining channels at the profile defaults.
        rig.engine.setLaserBench([225, 0, 0, 5])
        bytes = wire(rig)
        XCTAssertEqual(Array(bytes.prefix(5)), [225, 0, 0, 5, 64])

        rig.engine.setLaserBench(nil)
        bytes = wire(rig)
        XCTAssertEqual(bytes[0], 0, "back to the look: the show is stopped")
        XCTAssertEqual(bytes[3], 12)
    }

    // MARK: Preview

    func testVisualChannelsEqualTheBytesSentAndAreEmptyForOtherFixtures() throws {
        let rig = makeRig()
        rig.engine.setLaserLook(LaserFixture.drop)
        let before = rig.engine.sync { rig.transport.dmxPackets.count }
        let state = snapshot(rig)
        let packet = try XCTUnwrap(rig.engine.sync { Array(rig.transport.dmxPackets.dropFirst(before)) }.last)
        let sent = Array(packet.bytes.suffix(ArtNet.dmxSlots).prefix(34))
        let laser = try XCTUnwrap(state.fixtures.first { $0.profileID == LaserFixture.profileID })
        XCTAssertEqual(laser.channels, sent, "the preview shows the bytes on the wire")
        XCTAssertEqual(laser.channels[0], 225)
        XCTAssertEqual(laser.status, .live)
        for other in state.fixtures where other.profileID != LaserFixture.profileID {
            XCTAssertEqual(other.channels, [], "\(other.label) has no control channels")
        }

        // The control key ignores the bytes: a look that steps on the beat must not relayout the controls.
        // (The Drop look slides sideways all the time: a beat on it is somewhere else.)
        XCTAssertTrue(state.controlState.fixtures.allSatisfy { $0.channels.isEmpty })
        advance(rig, beats: 1)
        let next = snapshot(rig)
        XCTAssertNotEqual(next.fixtures.first { $0.profileID == LaserFixture.profileID }?.channels, laser.channels)
        XCTAssertEqual(next.controlState, state.controlState)

        rig.engine.setBlackout(true)
        let black = try XCTUnwrap(snapshot(rig).fixtures.first { $0.profileID == LaserFixture.profileID })
        XCTAssertEqual(black.channels, [UInt8](repeating: 0, count: 34))
    }

    func testPreviewShowsTheLaserWithTheOutputOff() throws {
        let rig = makeRig()
        rig.engine.setArmed(false)
        rig.engine.setLaserLook(look([4: .fixed(12)]))
        let state = snapshot(rig)
        let laser = try XCTUnwrap(state.fixtures.first { $0.profileID == LaserFixture.profileID })
        XCTAssertEqual(laser.status, .off)
        XCTAssertEqual(laser.channels[0], 225, "looks can be explored before any hardware is connected")
        XCTAssertEqual(laser.channels[3], 12)
    }

    func testPreviewOnlyLightsNeverCarryControlBytes() {
        let transport = FakeTransport()
        let clock = ManualClock()
        let engine = LightEngine(
            tempo: ManualTempo(), transport: transport, interfaces: { [Fixture.lan] }, library: library, clock: { clock.now },
            runsTimer: false)
        engine.setLaserLook(LaserFixture.drop)
        engine.setLaserBench([225, 1, 2, 3])
        var state = EngineSnapshot()
        engine.onSnapshot = { state = $0 }
        engine.stepForTesting()
        XCTAssertTrue(state.isDemo)
        XCTAssertFalse(state.fixtures.isEmpty)
        XCTAssertTrue(state.fixtures.allSatisfy { $0.status == .previewOnly && $0.channels.isEmpty })
    }

    // MARK: Scene colour

    func testSceneColourReachesTheLaserAndIsHeldThroughDarkFrames() {
        let rig = makeRig(scene: steady(dark))
        rig.engine.setLaserLook(look([12: .sceneColor]))
        XCTAssertEqual(wire(rig)[11], 0, "no colour seen yet: the channel default (the pattern's own colours)")

        rig.engine.setScene(.pulse, look: steady(red), immediate: true)
        XCTAssertEqual(wire(rig)[11], 8, "red")
        rig.engine.setScene(.pulse, look: steady(dark), immediate: true)
        XCTAssertEqual(wire(rig)[11], 8, "a dark frame keeps the last colour instead of flashing to multicolour")
        rig.engine.setScene(.pulse, look: steady(green), immediate: true)
        XCTAssertEqual(wire(rig)[11], 24, "green")

        // A colour override on the group reaches the laser like any light of the group.
        rig.engine.setGroupColor(LightColor(0, 0, 1), for: .center)
        XCTAssertEqual(wire(rig)[11], 40, "blue")
    }

    // MARK: Laser alone in its group

    func testAGroupWithOnlyALaserStillGetsOneColourSegment() {
        let alone = PatchRig(patch: laserOnlyPatch(), library: library)
        XCTAssertFalse(alone.isClassic)
        XCTAssertEqual(alone.black.groups.map(\.id), [laserGroup])
        XCTAssertEqual(alone.black.groups[0].light.rgb.count, 1, "the choreography's colour needs somewhere to land")
        XCTAssertEqual(alone.black.groups[0].light.cob.count, 0)
        XCTAssertEqual(alone.shadow(occupied: true).patch.fixtures.count, 0)
        XCTAssertEqual(LaserFixture.profile.rgbSegmentCount, 0, "the profile itself still has no RGB segment")

        // Other groups are sized as before: by the lights patched to them.
        let bar = RigGroup(id: RigGroupID("bar"), name: "Bar", position: StagePoint(x: 0.2, y: 0.5))
        var mixed = laserOnlyPatch()
        mixed.layout?.groups.append(bar)
        mixed.fixtures.append(PatchedFixture(label: "Par", profileID: "generic.rgbw4", universe: 0, address: 101, group: laserGroup))
        mixed.fixtures.append(PatchedFixture(label: "Tri", profileID: "varytec.tri380.25", universe: 0, address: 201, group: bar.id))
        let rig = PatchRig(patch: mixed, library: library)
        XCTAssertEqual(rig.black.groups.map(\.light.rgb.count), [1, 6])
        XCTAssertEqual(rig.black.groups.map(\.light.cob.count), [1, 3])
    }

    func testTheLaserAloneInItsGroupFollowsTheSceneColourAndBrightness() throws {
        let rig = makeRig(patch: laserOnlyPatch(), scene: steady(red))
        rig.engine.setLaserLook(look([12: .sceneColor], gate: .followScene))
        var bytes = wire(rig)
        XCTAssertEqual(bytes[0], 225, "the scene lights the laser's group")
        XCTAssertEqual(bytes[11], 8, "and gives it its colour (red)")

        // The built-in choreography of a plain pad reaches it too.
        rig.engine.setScene(.ambra, look: nil, immediate: true)
        rig.engine.setLaserLook(LaserFixture.calm)
        var lit = 0
        var colours = Set<UInt8>()
        for _ in 0..<16 {
            bytes = wire(rig)
            if bytes[0] == 225 { lit += 1 }
            colours.insert(bytes[11])
            advance(rig, beats: 0.5)
        }
        XCTAssertGreaterThan(lit, 0, "a plain House pad lights a laser-only rig")
        XCTAssertFalse(colours.contains(0), "the scene colour is never black: \(colours)")

        let state = snapshot(rig)
        XCTAssertEqual(state.fixtures.count, 1, "no preview-only light next to the laser")
        XCTAssertEqual(state.fixtures[0].channels.count, 34)
    }

    // MARK: Setup test

    func testTheSetupTestLightsTheLaserOnlyWhereItLightsItsGroup() {
        let rig = makeRig(patch: laserOnlyPatch(), playing: false)
        rig.engine.setLaserLook(look([12: .sceneColor], gate: .always))
        XCTAssertEqual(wire(rig)[0], 0, "stopped")
        rig.engine.runDiagnostic(LightColor(0, 1, 0), duration: 5, target: .all)
        var bytes = wire(rig)
        XCTAssertEqual(bytes[0], 225, "testing every light tests the laser")
        XCTAssertEqual(bytes[11], 24, "in the test colour")
        rig.engine.runDiagnostic(LightColor(0, 1, 0), duration: 5, target: .segment(0))
        bytes = wire(rig)
        XCTAssertEqual(bytes[0], 0, "a segment test of the bars leaves the laser dark, whatever the look's gate")
        rig.engine.cancelDiagnostic()
        XCTAssertEqual(wire(rig)[0], 0)
    }
}

// MARK: - Session

/// `ShowSession` choosing the look of the pad that starts, and editing the saved looks.
@MainActor
final class LaserSessionTests: XCTestCase {
    private var engine = RecordingShowEngine()
    private var store = FakeShowStore()
    private var presets = FakePresetStore()
    private var scheduler = ManualSaveScheduler()
    private let calm = LaserFixture.calm, groove = LaserFixture.groove, drop = LaserFixture.drop

    private func makeSession(
        bank: String = "house", prefs: Preferences = Preferences(), laser: LaserSettings = LaserSettings()
    ) -> ShowSession {
        let name = "LaserSessionTests.\(UUID().uuidString)"
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: name) }
        let defaults = UserDefaults(suiteName: name)!
        defaults.set(bank, forKey: DefaultsKey.sceneBank)
        return ShowSession(
            engine: engine, store: store, presets: presets, defaults: defaults, saveScheduler: scheduler, preferences: prefs,
            showSettings: ShowSettings(), laserSettings: laser)
    }

    private var sent: [String?] { engine.laserLooks.map { $0?.name } }

    func testLaunchAppliesTheLookOfTheSavedPad() {
        var prefs = Preferences()
        prefs.scene = .respiro
        let session = makeSession(prefs: prefs)
        XCTAssertTrue(engine.laserLooks.isEmpty, "nothing reaches the engine before launch")
        session.applyLaunchState()
        XCTAssertEqual(sent, ["Drop"])
        XCTAssertEqual(session.laserPad, LaserPad(bank: .house, slot: .respiro))
        XCTAssertEqual(session.laserLook, drop)
    }

    func testPadsSwitchLooksByAssignmentAndFallBackToTheDefault() {
        let session = makeSession()
        session.applyLaunchState()
        XCTAssertEqual(sent, ["Calm"], "Amber has no look of its own")
        session.selectScene(.pulse)
        XCTAssertEqual(sent, ["Calm"], "the same look is not sent twice")
        session.selectScene(.aurora)
        session.selectScene(.respiro)
        session.selectScene(.chase)
        XCTAssertEqual(sent, ["Calm", "Groove", "Drop", "Calm"])
        XCTAssertEqual(session.laserPad, LaserPad(bank: .house, slot: .chase))

        // The same slots of another built-in bank have their own assignments.
        session.setSceneBank(.club)
        XCTAssertEqual(sent.count, 4, "browsing banks starts nothing")
        session.selectScene(.aurora)
        XCTAssertEqual(session.laserPad, LaserPad(bank: .club, slot: .aurora))
        session.assignLaserLook(drop.id, toBank: .club, slot: .ambra)
        session.selectScene(.ambra)
        XCTAssertEqual(sent, ["Calm", "Groove", "Drop", "Calm", "Off", "Drop"], "the EDM bank keeps the laser dark outside the drop")
        XCTAssertEqual(session.laserSettings.assignments["club/ambra"], drop.id)
        XCTAssertEqual(session.laserSettings.assignments["house/ambra"], nil)
    }

    /// Drop 2 of the EDM bank is the laser's scene: with the starter settings its pad lights the laser.
    func testTheEDMBankLightsTheLaserOnDropTwo() {
        let session = makeSession(bank: "club")
        session.applyLaunchState()
        session.selectScene(.aurora)
        XCTAssertEqual(sent.last, "Off", "Breakdown and Build keep the laser dark")
        session.selectScene(.chase)
        XCTAssertEqual(session.laserPad, LaserPad(bank: .club, slot: .chase))
        XCTAssertEqual(sent.last, "Dots sweep", "a look of its own, so the second drop does not repeat the first")
        XCTAssertEqual(session.laserLook?.gate, .always, "lit whatever the dim lights do")
        session.selectScene(.pulse)
        XCTAssertEqual(session.laserPad, LaserPad(bank: .club, slot: .aurora))
        XCTAssertEqual(sent.last, "Off")
    }

    func testBuildDropGestureSwitchesLooks() {
        let session = makeSession()
        session.applyLaunchState()
        session.setBuildDropHeld(true)
        XCTAssertEqual(sent, ["Calm", "Groove"])
        XCTAssertEqual(session.laserPad, LaserPad(bank: .house, slot: .aurora))
        session.setBuildDropHeld(false)
        XCTAssertEqual(sent, ["Calm", "Groove", "Drop"])
        XCTAssertEqual(session.laserPad, LaserPad(bank: .house, slot: .respiro))
        session.setBuildDropHeld(false)
        XCTAssertEqual(sent.count, 3, "a release without a hold does nothing")

        session.perform(.buildHold(true))
        session.perform(.scene(.sunset))
        XCTAssertEqual(sent, ["Calm", "Groove", "Drop", "Groove", "Calm"], "MIDI pads take the same path")
    }

    func testPersonalScenesUseTheDefaultLookAndPadEditsUseTheirPad() {
        let session = makeSession()
        session.applyLaunchState()
        session.selectScene(.respiro)
        session.useCustomScene(CustomScene(name: "Mine", base: .respiro))
        XCTAssertNil(session.laserPad, "a personal scene is no pad")
        XCTAssertEqual(sent, ["Calm", "Drop", "Calm"])

        let edit = presets.upsert(CustomScene(name: "My build", presetSlot: .aurora, presetBank: .house, base: .aurora))
        session.selectScene(.aurora)
        XCTAssertEqual(session.activeCustomSceneID, edit.id)
        XCTAssertEqual(session.laserPad, LaserPad(bank: .house, slot: .aurora))
        XCTAssertEqual(sent.last, "Groove")
    }

    func testEditorPreviewUsesTheDraftsPadAndCancelRestoresTheLook() {
        let session = makeSession()
        session.applyLaunchState()
        session.selectScene(.pulse)
        XCTAssertTrue(session.beginEditing())
        session.previewCustomScene(session.presetDraft(.respiro))
        XCTAssertEqual(sent, ["Calm", "Drop"], "the editor shows the pad with its laser look")
        XCTAssertTrue(session.cancelEditing())
        XCTAssertEqual(sent, ["Calm", "Drop", "Calm"])
        XCTAssertEqual(session.laserPad, LaserPad(bank: .house, slot: .pulse))

        XCTAssertTrue(session.beginEditing())
        let draft = session.presetDraft(.aurora)
        session.previewCustomScene(draft)
        XCTAssertTrue(session.finishEditing(draft))
        XCTAssertEqual(sent.last, "Groove")
        XCTAssertEqual(session.laserPad, LaserPad(bank: .house, slot: .aurora))
    }

    func testCancellingAQueuedPadReturnsToTheLookOfWhatKeepsPlaying() {
        let session = makeSession()
        session.applyLaunchState()
        session.selectScene(.respiro)
        XCTAssertEqual(sent, ["Calm", "Drop"])
        session.cancelPendingLaunch()
        engine.pendingCancel?(.ambra, nil)
        XCTAssertEqual(sent, ["Calm", "Drop", "Calm"])
        XCTAssertEqual(session.laserPad, LaserPad(bank: .house, slot: .ambra))

        session.selectScene(.pulse)
        session.cancelPendingLaunch()
        engine.pendingCancel?(.aurora, ClubSceneBank.scene(for: .aurora))
        XCTAssertEqual(session.laserPad, LaserPad(bank: .club, slot: .aurora))
        XCTAssertEqual(sent.last, "Off")
    }

    func testAssigningTheRunningPadSwitchesAtOnceAndIsSavedDebounced() {
        let session = makeSession()
        var changes = 0
        session.onChange = { changes += 1 }
        session.applyLaunchState()
        session.selectScene(.pulse)
        changes = 0
        session.assignLaserLook(drop.id, toBank: .house, slot: .pulse)
        XCTAssertEqual(sent, ["Calm", "Drop"])
        XCTAssertGreaterThan(changes, 0, "the UI hears about it")
        XCTAssertTrue(store.lasers.isEmpty, "saved after the debounce")
        scheduler.fire()
        XCTAssertEqual(store.lasers.count, 1)
        XCTAssertEqual(store.lasers.last, session.laserSettings)
        XCTAssertEqual(store.lasers.last?.assignments["house/pulse"], drop.id)

        // Another pad's assignment changes nothing on stage.
        session.assignLaserLook(groove.id, toBank: .house, slot: .chase)
        XCTAssertEqual(sent.count, 2)
        // nil removes the assignment: back to the default look.
        session.assignLaserLook(nil, toBank: .house, slot: .pulse)
        XCTAssertEqual(sent, ["Calm", "Drop", "Calm"])
        XCTAssertNil(session.laserSettings.assignments["house/pulse"])
        // An unknown look cannot be assigned.
        session.assignLaserLook(UUID(), toBank: .house, slot: .pulse)
        XCTAssertNil(session.laserSettings.assignments["house/pulse"])

        // Later saves do not write laser.json again while nothing changed.
        scheduler.fire()
        let written = store.lasers.count
        session.setMaster(0.5)
        scheduler.fire()
        XCTAssertEqual(store.lasers.count, written)
    }

    func testALaserSaveIsNotLostWhenAnotherSaveIsScheduledAfterIt() {
        let session = makeSession()
        session.applyLaunchState()
        session.assignLaserLook(drop.id, toBank: .house, slot: .pulse)
        session.setMaster(0.4)
        scheduler.fire()
        XCTAssertEqual(store.lasers.last?.assignments["house/pulse"], drop.id)
        XCTAssertEqual(store.preferences.last?.master, 0.4)
    }

    func testUpsertAddsAndUpdatesLooksLive() {
        let session = makeSession()
        session.applyLaunchState()
        var edited = calm
        edited.controls[4] = .fixed(9)
        session.upsertLaserLook(edited)
        XCTAssertEqual(engine.laserLooks.last??.controls[4], .fixed(9), "editing the running look reaches the engine")
        XCTAssertEqual(session.laserSettings.looks.count, LaserLook.starters.count)
        XCTAssertEqual(session.laserSettings.looks[0], edited)

        let sentBefore = engine.laserLooks.count
        let added = session.upsertLaserLook(LaserLook(name: "  Tunnel \n", gate: .always, controls: [4: .fixed(30)]))
        XCTAssertEqual(added.name, "Tunnel")
        XCTAssertEqual(session.laserSettings.looks.map(\.name), LaserLook.starters.map(\.name) + ["Tunnel"])
        XCTAssertEqual(engine.laserLooks.count, sentBefore, "a look nobody plays changes nothing on stage")
        scheduler.fire()
        XCTAssertEqual(store.lasers.last?.looks.count, LaserLook.starters.count + 1)
    }

    func testDeletingALookRemovesItsAssignmentsAndMovesTheDefault() {
        let session = makeSession()
        session.applyLaunchState()
        session.selectScene(.respiro)
        XCTAssertEqual(sent, ["Calm", "Drop"])

        XCTAssertTrue(session.deleteLaserLook(drop.id))
        let added = LaserLook.addedStarters
        XCTAssertEqual(session.laserSettings.looks.map(\.name), ["Calm", "Groove", "Off"] + added.map(\.name))
        XCTAssertNil(session.laserSettings.assignments["house/respiro"])
        XCTAssertNil(session.laserSettings.assignments["club/respiro"])
        XCTAssertEqual(session.laserSettings.assignments["house/aurora"], groove.id)
        XCTAssertEqual(sent, ["Calm", "Drop", "Calm"], "the running pad falls back to the default look")

        // Deleting the default look makes the first remaining look the default.
        XCTAssertTrue(session.deleteLaserLook(calm.id))
        XCTAssertEqual(session.laserSettings.defaultLook, groove.id)
        XCTAssertEqual(sent.last, "Groove")
        XCTAssertTrue(session.deleteLaserLook(LaserLook.starters[3].id))
        XCTAssertNil(session.laserSettings.assignments["club/aurora"])
        for look in added { XCTAssertTrue(session.deleteLaserLook(look.id), look.name) }
        XCTAssertNil(session.laserSettings.assignments["club/chase"], "Drop 2 lost its Dots sweep")
        // The last look stays: there is always a default.
        XCTAssertFalse(session.deleteLaserLook(groove.id))
        XCTAssertFalse(session.deleteLaserLook(UUID()))
        XCTAssertEqual(session.laserSettings.looks.map(\.name), ["Groove"])
    }

    func testDefaultLookCanBeChosenAndSettingsReplacedWhole() {
        let session = makeSession()
        session.applyLaunchState()
        session.setDefaultLaserLook(drop.id)
        XCTAssertEqual(session.laserSettings.defaultLook, drop.id)
        XCTAssertEqual(sent, ["Calm", "Drop"], "Amber plays the default look")
        session.setDefaultLaserLook(UUID())
        XCTAssertEqual(session.laserSettings.defaultLook, drop.id, "an unknown look cannot be the default")

        var settings = LaserSettings()
        settings.assignments = ["house/ambra": groove.id]
        settings.defaultLook = UUID()
        session.setLaserSettings(settings)
        XCTAssertEqual(session.laserSettings.defaultLook, calm.id, "replaced settings are sanitized")
        XCTAssertEqual(sent.last, "Groove")
        scheduler.fire()
        XCTAssertEqual(store.lasers.last, session.laserSettings)
    }

    func testAnAssignmentToAMissingLookIsIgnored() {
        var settings = LaserSettings()
        settings.assignments["house/ambra"] = UUID()
        let session = makeSession(laser: settings)
        session.applyLaunchState()
        XCTAssertEqual(sent, ["Calm"])
        XCTAssertEqual(session.laserSettings.assignments.count, 7, "the entry itself is kept")
    }

    func testAFailedLaserSaveIsReported() {
        let session = makeSession()
        session.applyLaunchState()
        store.fails = true
        session.assignLaserLook(drop.id, toBank: .house, slot: .pulse)
        scheduler.fire()
        XCTAssertEqual(session.storageErrors, ["Could not save preferences: disk full", "Could not save the laser looks: disk full"])
        store.fails = false
        session.savePreferencesNow()
        XCTAssertEqual(store.lasers.last?.assignments["house/pulse"], drop.id, "the next save writes it")
    }
}

// MARK: - laser.json

final class LaserSettingsTests: XCTestCase {
    private let calm = LaserFixture.calm, groove = LaserFixture.groove, drop = LaserFixture.drop

    private func decode(_ json: String) throws -> LaserSettings {
        try JSONDecoder().decode(LaserSettings.self, from: Data(json.utf8))
    }

    func testDefaultsAreTheStartersWithHouseOnGrooveAndDropAndTheEDMBankLitOnlyInItsTwoDrops() {
        let settings = LaserSettings()
        let off = LaserLook.starters[3], dots = LaserLook.starters[4]
        XCTAssertEqual(settings.starterVersion, LaserSettings.currentStarters)
        XCTAssertEqual(settings.looks, LaserLook.starters)
        XCTAssertEqual(settings.defaultLook, calm.id)
        XCTAssertEqual(
            settings.assignments,
            [
                "house/aurora": groove.id, "house/respiro": drop.id,
                "club/ambra": off.id, "club/aurora": off.id, "club/respiro": drop.id, "club/chase": dots.id,
            ])
        XCTAssertEqual(settings.look(bank: .club, slot: .ambra)?.gate, .off)
        XCTAssertEqual(settings.look(bank: .club, slot: .aurora)?.gate, .off)
        XCTAssertEqual(settings.look(bank: .club, slot: .respiro)?.gate, .always)
        // Drop 2 is the laser's scene: the lights stay low, so its look is lit whatever they do. It is
        // another look than Drop's: the row of dots sliding from side to side.
        XCTAssertEqual(settings.look(bank: .club, slot: .chase), dots)
        XCTAssertEqual(settings.look(bank: .club, slot: .chase)?.name, "Dots sweep")
        XCTAssertEqual(settings.look(bank: .club, slot: .chase)?.gate, .always)
        XCTAssertEqual(settings.assignedLookID(bank: .club, slot: .chase), dots.id)
        XCTAssertNil(settings.assignedLookID(bank: .house, slot: .chase), "House Chase keeps the default look")
        XCTAssertEqual(LaserSettings.key(bank: .club, slot: .respiro), "club/respiro")
        XCTAssertEqual(settings.look(bank: .house, slot: .aurora), groove)
        XCTAssertEqual(settings.look(bank: .club, slot: .respiro), drop)
        XCTAssertEqual(settings.look(bank: .house, slot: .ambra), calm)
        XCTAssertEqual(settings.look(bank: .user(), slot: .aurora), calm, "a user bank starts on the default look")
        XCTAssertEqual(settings.look(bank: nil, slot: nil), calm)
        XCTAssertEqual(settings.assignedLookID(bank: .house, slot: .aurora), groove.id)
        XCTAssertNil(settings.assignedLookID(bank: .house, slot: .ambra))
    }

    func testAnEmptyObjectDecodesToTheDefaults() throws {
        XCTAssertEqual(try decode("{}"), LaserSettings())
    }

    /// `laser.json` as saved before the EDM bank had Drop 2. Its assignments are kept as they are: the
    /// new pad has none, so it plays the default look until the user gives it one. A file without
    /// assignments takes the starter ones, Drop 2 on Drop among them.
    func testAFileSavedBeforeDropTwoKeepsItsAssignments() throws {
        let off = LaserLook.starters[3]
        let old = """
            {"assignments": {
               "house/aurora": "\(groove.id.uuidString)", "house/respiro": "\(drop.id.uuidString)",
               "club/ambra": "\(off.id.uuidString)", "club/aurora": "\(off.id.uuidString)", "club/respiro": "\(drop.id.uuidString)"
             },
             "defaultLook": "\(calm.id.uuidString)"}
            """
        let settings = try decode(old)
        XCTAssertEqual(settings.looks, LaserLook.starters)
        XCTAssertEqual(settings.assignments.count, 5)
        XCTAssertNil(settings.assignments["club/chase"])
        XCTAssertNil(settings.assignedLookID(bank: .club, slot: .chase))
        XCTAssertEqual(settings.look(bank: .club, slot: .chase), calm, "the default look, as for any pad without one")
        XCTAssertEqual(settings.look(bank: .club, slot: .respiro), drop)
        XCTAssertEqual(try decode(String(decoding: JSONEncoder().encode(settings), as: UTF8.self)), settings)

        let bare = try decode(#"{"defaultLook":"\#(calm.id.uuidString)"}"#)
        XCTAssertEqual(bare.assignments, LaserSettings().assignments)
        XCTAssertEqual(bare.look(bank: .club, slot: .chase), LaserLook.starters[4])
    }

    func testRoundTrip() throws {
        var settings = LaserSettings()
        settings.upsert(LaserLook(name: "Tunnel", gate: .always, controls: [4: .steps(values: [1, 2], everyBeats: 2), 12: .sceneColor]))
        settings.assign(settings.looks[3].id, bank: .house, slot: .pulse)
        settings.defaultLook = groove.id
        let data = try JSONEncoder().encode(settings)
        XCTAssertEqual(try JSONDecoder().decode(LaserSettings.self, from: data), settings)

        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["looks", "assignments", "defaultLook", "starters"])
        XCTAssertEqual(object["starters"] as? Int, LaserSettings.currentStarters)
        XCTAssertEqual((object["assignments"] as? [String: String])?["house/pulse"], settings.looks[3].id.uuidString)
        XCTAssertEqual(object["defaultLook"] as? String, groove.id.uuidString)
    }

    func testGarbledEntriesAreSkippedAndUnknownKeysIgnored() throws {
        let json = """
            {
              "version": 9, "somethingNew": {"a": 1},
              "looks": [
                {"id": "\(calm.id.uuidString)", "name": "Calm", "gate": "followScene", "controls": {"4": {"fixed": 2}}, "extra": true},
                {"name": "no id"},
                17,
                {"id": "not a uuid", "name": "Bad"},
                {"id": "5A5E0000-0000-4000-8000-000000000001", "name": "Mine", "gate": "always",
                 "controls": {"4": {"fixed": 7}, "zero": {"fixed": 1}, "6": {"warp": 3}}},
                {"id": "\(calm.id.uuidString)", "name": "Duplicate"}
              ],
              "assignments": {
                "house/pulse": "5A5E0000-0000-4000-8000-000000000001",
                "house/chase": "nonsense",
                "house/ambra": 12,
                "club/aurora": "\(drop.id.uuidString)"
              },
              "defaultLook": "5A5E0000-0000-4000-8000-000000000001"
            }
            """
        let settings = try decode(json)
        // The file is from before the looks added since: it gets them once, after its own.
        XCTAssertEqual(settings.looks.map(\.name), ["Calm", "Mine"] + LaserLook.addedStarters.map(\.name))
        XCTAssertEqual(settings.looks[0].controls, [4: .fixed(2)], "a starter look the user changed is kept")
        XCTAssertEqual(settings.looks[1].controls, [4: .fixed(7)])
        let mine = settings.looks[1].id
        XCTAssertEqual(settings.assignments, ["house/pulse": mine, "club/aurora": drop.id])
        XCTAssertEqual(settings.defaultLook, mine)
        XCTAssertEqual(settings.look(bank: .house, slot: .pulse)?.name, "Mine")
        XCTAssertEqual(settings.look(bank: .club, slot: .aurora)?.name, "Mine", "Drop is not among the looks: the default plays")
        XCTAssertNil(settings.assignedLookID(bank: .club, slot: .aurora))
    }

    func testBrokenDefaultsAndEmptyListsFallBackSafely() throws {
        // A default that names no look becomes the first look; a missing one too.
        let other = try decode(#"{"looks":[{"id":"5A5E0000-0000-4000-8000-000000000002","name":"Only"}],"defaultLook":"nope"}"#)
        XCTAssertEqual(other.defaultLook, other.looks[0].id)
        XCTAssertEqual(other.look(bank: .house, slot: .aurora)?.name, "Only", "the starter assignments name looks that are gone")
        // No look at all would leave the laser without a look: the starters come back.
        let none = try decode(#"{"looks":[],"assignments":{}}"#)
        XCTAssertEqual(none.looks, LaserLook.starters)
        XCTAssertEqual(none.defaultLook, calm.id)
        XCTAssertEqual(none.assignments, [:])
        // A nameless look gets a name.
        XCTAssertEqual(try decode(#"{"looks":[{"id":"5A5E0000-0000-4000-8000-000000000003","name":"   "}]}"#).looks[0].name, "Look")
        // A file that is not an object, or whose looks are not a list, is unreadable (and kept aside by the store).
        XCTAssertThrowsError(try decode("[1, 2]"))
        XCTAssertThrowsError(try decode(#"{"looks": "all of them"}"#))
        XCTAssertThrowsError(try decode(#"{"assignments": [1]}"#))
    }

    /// `laser.json` as a build before the EDM bank wrote it: three looks, Build and Drop of both banks assigned.
    private let savedBeforeTheEDMBank = #"""
        {"looks":[
          {"id":"1A5E0000-0000-4000-8000-000000000001","name":"Calm","gate":"followScene","controls":{"4":{"fixed":2}}},
          {"id":"1A5E0000-0000-4000-8000-000000000002","name":"Groove","gate":"followScene","controls":{"4":{"fixed":6}}},
          {"id":"1A5E0000-0000-4000-8000-000000000003","name":"Drop","gate":"always","controls":{"4":{"fixed":9}}}],
         "assignments":{"house/aurora":"1A5E0000-0000-4000-8000-000000000002","house/respiro":"1A5E0000-0000-4000-8000-000000000003",
                        "club/aurora":"1A5E0000-0000-4000-8000-000000000002","club/respiro":"1A5E0000-0000-4000-8000-000000000003"},
         "defaultLook":"1A5E0000-0000-4000-8000-000000000001"}
        """#

    func testAFileSavedBeforeTheEDMBankLightsTheLaserOnlyInTheDrops() throws {
        let settings = try decode(savedBeforeTheEDMBank)
        XCTAssertEqual(settings.looks.map(\.name), ["Calm", "Groove", "Drop", "Off"] + LaserLook.addedStarters.map(\.name))
        XCTAssertEqual(settings.looks[0].controls[4], .fixed(2), "the user's own tuning of a look is kept")
        XCTAssertEqual(settings.look(bank: .club, slot: .ambra)?.gate, .off)
        XCTAssertEqual(settings.look(bank: .club, slot: .aurora)?.gate, .off)
        XCTAssertEqual(settings.look(bank: .club, slot: .respiro)?.name, "Drop")
        XCTAssertEqual(settings.look(bank: .club, slot: .chase)?.name, "Drop")
        XCTAssertEqual(settings.look(bank: .house, slot: .aurora)?.name, "Groove", "House is untouched")
        XCTAssertEqual(settings.defaultLook, calm.id)
        // Saved again and read again it stays as it is.
        XCTAssertEqual(try JSONDecoder().decode(LaserSettings.self, from: JSONEncoder().encode(settings)), settings)
    }

    func testAssignmentsTheUserMadeForTheBankAreLeftAlone() throws {
        let own = savedBeforeTheEDMBank.replacingOccurrences(
            of: #""club/aurora":"1A5E0000-0000-4000-8000-000000000002""#, with: #""club/aurora":"1A5E0000-0000-4000-8000-000000000003""#)
        let settings = try decode(own)
        XCTAssertEqual(settings.looks.map(\.name), ["Calm", "Groove", "Drop"] + LaserLook.addedStarters.map(\.name))
        XCTAssertFalse(settings.looks.contains { $0.gate == .off }, "no Off look: the bank was arranged by the user")
        XCTAssertEqual(settings.look(bank: .club, slot: .aurora)?.name, "Drop", "Build on the Drop look was the user's choice")
        XCTAssertNil(settings.assignments["club/ambra"])

        let more = savedBeforeTheEDMBank.replacingOccurrences(
            of: #""club/aurora""#, with: #""club/pulse":"1A5E0000-0000-4000-8000-000000000001","club/aurora""#)
        XCTAssertFalse(try decode(more).looks.contains { $0.gate == .off }, "a third assignment of the bank: theirs too")
    }

    // MARK: Starter looks of an earlier version

    /// `laser.json` as the versions before the Shapes looks wrote it: the four starter looks untouched
    /// (their patterns were all one cartoon on the real unit), both drops of the EDM bank on Drop, and
    /// no `starters` number. `dropEvery` is 1 in the first version and 4 in the one after.
    private func savedWithTheFirstStarters(dropEvery: Int = 4, calmPattern: Int = 2) -> String {
        """
        {"looks":[
          {"id":"1A5E0000-0000-4000-8000-000000000001","name":"Calm","gate":"followScene",
           "controls":{"12":{"sceneColor":true},"4":{"fixed":\(calmPattern)},"6":{"fixed":196}}},
          {"id":"1A5E0000-0000-4000-8000-000000000002","name":"Groove","gate":"followScene",
           "controls":{"12":{"sceneColor":true},"4":{"steps":{"everyBeats":4,"values":[2,6,10,14]}},"6":{"energy":{"high":223,"low":192}}}},
          {"id":"1A5E0000-0000-4000-8000-000000000003","name":"Drop","gate":"always",
           "controls":{"12":{"fixed":176},"4":{"steps":{"everyBeats":\(dropEvery),"values":[1,5,9,13,17,21,25,29]}},
                       "5":{"energy":{"high":223,"low":192}},"6":{"energy":{"high":255,"low":224}}}},
          {"id":"1A5E0000-0000-4000-8000-000000000004","name":"Off","gate":"off","controls":{}},
          {"id":"5A5E0000-0000-4000-8000-000000000009","name":"Mine","gate":"always","controls":{"4":{"fixed":7}}}],
         "assignments":{"club/ambra":"1A5E0000-0000-4000-8000-000000000004","club/aurora":"1A5E0000-0000-4000-8000-000000000004",
                        "club/chase":"1A5E0000-0000-4000-8000-000000000003","club/respiro":"1A5E0000-0000-4000-8000-000000000003",
                        "house/aurora":"1A5E0000-0000-4000-8000-000000000002","house/respiro":"1A5E0000-0000-4000-8000-000000000003",
                        "house/pulse":"5A5E0000-0000-4000-8000-000000000009"},
         "defaultLook":"1A5E0000-0000-4000-8000-000000000001"}
        """
    }

    func testAFileWithTheFirstStarterLooksGetsTodaysOnce() throws {
        let now = LaserLook.starters
        for dropEvery in [1, 4] {
            let settings = try decode(savedWithTheFirstStarters(dropEvery: dropEvery))
            XCTAssertEqual(settings.starterVersion, LaserSettings.currentStarters)
            XCTAssertEqual(Array(settings.looks.prefix(4)), Array(now.prefix(4)), "untouched starter looks become today's")
            XCTAssertEqual(settings.looks[4].name, "Mine")
            XCTAssertEqual(settings.looks[4].controls, [4: .fixed(7)], "the user's own look is as it was")
            XCTAssertEqual(Array(settings.looks.dropFirst(5)), LaserLook.addedStarters, "the looks added since come after")
            XCTAssertEqual(settings.look(bank: .club, slot: .respiro), now[2], "Drop keeps the Drop look, which now moves")
            XCTAssertEqual(settings.look(bank: .club, slot: .chase)?.name, "Dots sweep", "Drop 2 gets a look of its own")
            XCTAssertEqual(settings.look(bank: .house, slot: .respiro), now[2])
            XCTAssertEqual(settings.look(bank: .house, slot: .pulse)?.name, "Mine")
            XCTAssertEqual(settings.look(bank: .club, slot: .aurora)?.gate, .off)
            XCTAssertEqual(settings.defaultLook, calm.id)

            // Saved, it says which starter looks it has, so what the user does next is not undone.
            var mine = settings
            XCTAssertTrue(mine.delete(now[5].id), "Dots run is not wanted")
            mine.assign(drop.id, bank: .club, slot: .chase)
            let data = try JSONEncoder().encode(mine)
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            XCTAssertEqual(object["starters"] as? Int, LaserSettings.currentStarters)
            let again = try JSONDecoder().decode(LaserSettings.self, from: data)
            XCTAssertEqual(again, mine)
            XCTAssertFalse(again.looks.contains { $0.id == now[5].id }, "a deleted look stays deleted")
            XCTAssertEqual(again.look(bank: .club, slot: .chase), now[2], "the user's choice for Drop 2 stays")
        }
    }

    func testStarterLooksTheUserChangedAreKeptByTheUpgrade() throws {
        // Calm was given another pattern on the bench: it is the user's now. The others were not touched.
        let tuned = try decode(savedWithTheFirstStarters(calmPattern: 9))
        XCTAssertEqual(tuned.looks[0].controls[4], .fixed(9))
        XCTAssertNil(tuned.looks[0].controls[3], "not moved to the Shapes library behind the user's back")
        XCTAssertEqual(tuned.looks[1], LaserLook.starters[1])
        XCTAssertEqual(tuned.looks[2], LaserLook.starters[2])

        // A Drop look of the user's stays, and so does Drop 2 on it.
        let own = savedWithTheFirstStarters().replacingOccurrences(of: #""values":[1,5,9,13,17,21,25,29]"#, with: #""values":[40,80]"#)
        let settings = try decode(own)
        XCTAssertEqual(settings.looks[2].controls[4], .steps(values: [40, 80], everyBeats: 4))
        XCTAssertEqual(settings.look(bank: .club, slot: .chase), settings.looks[2])
        XCTAssertEqual(Array(settings.looks.suffix(5)), LaserLook.addedStarters, "the new looks are offered all the same")

        // Drop 2 on another look than Drop was a choice too.
        let moved = savedWithTheFirstStarters().replacingOccurrences(
            of: #""club/chase":"1A5E0000-0000-4000-8000-000000000003""#, with: #""club/chase":"5A5E0000-0000-4000-8000-000000000009""#)
        XCTAssertEqual(try decode(moved).look(bank: .club, slot: .chase)?.name, "Mine")
    }

    func testAFileThatAlreadyHasTodaysStarterLooksIsReadAsItIs() throws {
        // Today's number: nothing is added or replaced, even a look that equals an earlier starter.
        let current = String(savedWithTheFirstStarters().dropLast()) + #", "starters": \#(LaserSettings.currentStarters)}"#
        let settings = try decode(current)
        XCTAssertEqual(settings.looks.count, 5)
        XCTAssertEqual(settings.looks[2].controls[4], .steps(values: [1, 5, 9, 13, 17, 21, 25, 29], everyBeats: 4))
        XCTAssertEqual(settings.look(bank: .club, slot: .chase), settings.looks[2])
        // A number from a later version, or something that is no number, changes nothing either way.
        let later = String(savedWithTheFirstStarters().dropLast()) + #", "starters": 7}"#
        XCTAssertEqual(try decode(later).starterVersion, 7)
        XCTAssertEqual(try decode(later).looks.count, 5)
        let odd = String(savedWithTheFirstStarters().dropLast()) + #", "starters": "two"}"#
        XCTAssertEqual(try decode(odd).looks.count, 10, "read as a file without the number")
    }

    /// `laser.json` of the version that drew shapes but left turning, zooming and running to the unit
    /// (`"starters": 2`): on the real laser those looks stood still. The user deleted Shape sweep, put
    /// Drop 2 on Drop and tuned Shape pulse.
    func testAFileWithTheLooksThatStoodStillGetsTheOnesThatMove() throws {
        let saved = """
            {"looks":[
              {"id":"1A5E0000-0000-4000-8000-000000000001","name":"Calm","gate":"followScene",
               "controls":{"3":{"fixed":240},"4":{"fixed":20},"6":{"fixed":196},"12":{"sceneColor":true}}},
              {"id":"1A5E0000-0000-4000-8000-000000000003","name":"Drop","gate":"always",
               "controls":{"3":{"fixed":240},"4":{"fixed":20},"6":{"energy":{"low":204,"high":223}},
                           "7":{"glide":{"values":[0,127],"everyBeats":2}},"12":{"fixed":176}}},
              {"id":"1A5E0000-0000-4000-8000-000000000004","name":"Off","gate":"off","controls":{}},
              {"id":"1A5E0000-0000-4000-8000-000000000005","name":"Dots sweep","gate":"always",
               "controls":{"3":{"fixed":240},"4":{"fixed":35},"7":{"glide":{"values":[0,127],"everyBeats":1}},"12":{"fixed":176}}},
              {"id":"1A5E0000-0000-4000-8000-000000000006","name":"Dots run","gate":"always",
               "controls":{"3":{"fixed":240},"4":{"fixed":35},"7":{"energy":{"low":232,"high":255}},"12":{"fixed":176}}},
              {"id":"1A5E0000-0000-4000-8000-000000000007","name":"Shape spin","gate":"always",
               "controls":{"3":{"fixed":240},"4":{"fixed":20},"6":{"energy":{"low":204,"high":223}},"12":{"fixed":176}}},
              {"id":"1A5E0000-0000-4000-8000-000000000009","name":"Shape pulse","gate":"always",
               "controls":{"3":{"fixed":240},"4":{"fixed":20},"5":{"energy":{"low":150,"high":223}},"6":{"fixed":196},"12":{"fixed":176}}}],
             "assignments":{"club/chase":"1A5E0000-0000-4000-8000-000000000003","club/respiro":"1A5E0000-0000-4000-8000-000000000007"},
             "defaultLook":"1A5E0000-0000-4000-8000-000000000001", "starters": 2}
            """
        let settings = try decode(saved)
        let now = LaserLook.starters
        XCTAssertEqual(settings.starterVersion, LaserSettings.currentStarters)
        XCTAssertEqual(settings.looks.map(\.name), ["Calm", "Drop", "Off", "Dots sweep", "Dots run", "Shape spin", "Shape pulse"])
        XCTAssertEqual(settings.looks[0], now[0], "Calm turns by the app now")
        XCTAssertEqual(settings.looks[1], now[2])
        XCTAssertEqual(settings.looks[4], now[5], "Dots run runs")
        XCTAssertEqual(settings.looks[5], now[6], "Shape spin spins")
        XCTAssertEqual(settings.looks[6].controls[5], .energy(low: 150, high: 223), "a look the user tuned is theirs")
        XCTAssertFalse(settings.looks.contains { $0.name == "Shape sweep" || $0.name == "Groove" }, "what the user deleted stays deleted")
        XCTAssertEqual(settings.look(bank: .club, slot: .chase), now[2], "Drop 2 stays where the user put it")
        XCTAssertEqual(settings.look(bank: .club, slot: .respiro), now[6])
        XCTAssertEqual(try decode(String(decoding: JSONEncoder().encode(settings), as: UTF8.self)), settings)
    }

    func testEditingRules() {
        var settings = LaserSettings()
        settings.assign(UUID(), bank: .house, slot: .pulse)
        XCTAssertNil(settings.assignments["house/pulse"], "only an existing look can be assigned")
        settings.assign(drop.id, bank: .house, slot: .pulse)
        XCTAssertEqual(settings.assignments["house/pulse"], drop.id)

        var renamed = groove
        renamed.name = String(repeating: "x", count: 100)
        settings.upsert(renamed)
        XCTAssertEqual(settings.looks[1].name.count, LaserSettings.maxNameLength)
        XCTAssertEqual(settings.looks.count, LaserLook.starters.count)

        let off = LaserLook.starters[3], dots = LaserLook.starters[4]
        XCTAssertTrue(settings.delete(drop.id))
        XCTAssertEqual(
            settings.assignments,
            ["house/aurora": groove.id, "club/ambra": off.id, "club/aurora": off.id, "club/chase": dots.id])
        for look in LaserLook.addedStarters { XCTAssertTrue(settings.delete(look.id), look.name) }
        XCTAssertEqual(settings.assignments, ["house/aurora": groove.id, "club/ambra": off.id, "club/aurora": off.id])
        XCTAssertTrue(settings.delete(off.id))
        XCTAssertEqual(settings.assignments, ["house/aurora": groove.id])
        XCTAssertTrue(settings.delete(calm.id))
        XCTAssertEqual(settings.defaultLook, groove.id)
        XCTAssertFalse(settings.delete(groove.id), "the last look cannot be deleted")
        XCTAssertEqual(settings, settings.sanitized)
    }

    // MARK: File

    private func makeStore() throws -> ConfigStore {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("rays-laser-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return ConfigStore(directory: directory)
    }

    func testMissingFileLoadsTheDefaultsWithoutAnIssue() throws {
        let store = try makeStore()
        XCTAssertEqual(store.laserURL.lastPathComponent, "laser.json")
        XCTAssertEqual(store.laserURL.deletingLastPathComponent().path, store.showURL.deletingLastPathComponent().path)
        var issue: String?
        XCTAssertEqual(store.loadLaserSettings(issue: &issue), LaserSettings())
        XCTAssertNil(issue)
        XCTAssertEqual(store.loadLaserSettings(), LaserSettings())
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.laserURL.path), "loading writes nothing")
    }

    func testSavedFileLoadsBack() throws {
        let store = try makeStore()
        var settings = LaserSettings()
        settings.upsert(LaserLook(name: "Tunnel", gate: .off, controls: [5: .energy(low: 10, high: 90)]))
        settings.assign(drop.id, bank: .house, slot: .chase)
        try store.saveLaserSettings(settings)
        var issue: String?
        XCTAssertEqual(store.loadLaserSettings(issue: &issue), settings)
        XCTAssertNil(issue)
        let text = try String(contentsOf: store.laserURL, encoding: .utf8)
        XCTAssertTrue(text.contains("\"house\\/chase\"") || text.contains("\"house/chase\""))
    }

    func testDamagedFileIsKeptAsideAndReported() throws {
        let store = try makeStore()
        let damaged = Data("{\"looks\": [ this is not JSON".utf8)
        try damaged.write(to: store.laserURL)
        var issue: String?
        XCTAssertEqual(store.loadLaserSettings(issue: &issue), LaserSettings())
        let message = try XCTUnwrap(issue)
        XCTAssertTrue(message.contains("laser.json"))
        XCTAssertTrue(message.contains("laser.unreadable.json"))
        let copy = store.directory.appendingPathComponent("laser.unreadable.json")
        XCTAssertEqual(try Data(contentsOf: copy), damaged)
        try store.saveLaserSettings(LaserSettings())
        XCTAssertEqual(try Data(contentsOf: copy), damaged, "the next save keeps the damaged original")
    }
}
