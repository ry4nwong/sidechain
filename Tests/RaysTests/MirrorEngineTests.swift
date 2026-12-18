import XCTest
@testable import RaysOutput
@testable import RaysTempo
@testable import RaysCore
@testable import RaysEngine

/// The mirror on the 30 Hz path: the colour composed for one patched fixture is handed to a sink
/// every frame, and it is black whenever the lights are not wanted.
final class MirrorEngineTests: XCTestCase {
    /// A tempo that stands still (120 BPM, no Link peers).
    private final class ManualTempo: TempoSource {
        var beat = 0.0
        func capture() -> TempoSnapshot { TempoSnapshot(bpm: 120, beat: beat, phase: beat - 4 * (beat / 4).rounded(.down)) }
        func setTempo(_ bpm: Double) {}
        func setStartStopSync(_ enabled: Bool) {}
    }

    /// What the sink was given, in order. `@unchecked Sendable`: `values` is only touched under `lock`
    /// (the sink runs on the engine queue, the test reads from its own thread).
    private final class Recorder: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [RGB8] = []

        func record(_ color: RGB8) { lock.withLock { values.append(color) } }
        var all: [RGB8] { lock.withLock { values } }
        var count: Int { lock.withLock { values.count } }
        var last: RGB8? { lock.withLock { values.last } }
    }

    private struct Rig {
        var engine: LightEngine
        var transport: FakeTransport
        var clock: ManualClock
        var recorder: Recorder
    }

    private let library = ProfileLibrary()
    private let ropeID = UUID()
    private let red = SceneRGB(r: 1, g: 0, b: 0)
    private let fullRed = RGB8(r: 255, g: 0, b: 0)

    /// The rope as the ready-made rig patches it: one RGB light at address 35, alone in its group.
    private func ropePatch(profileID: String = "generic.rgb3", custom: [FixtureProfile] = [], confirmed: Bool = true) -> Patch {
        let group = RigGroup(id: RopeRig.group, name: "Rope", shape: .strip, position: StagePoint(x: 0.5, y: 0.5))
        let rope = PatchedFixture(
            id: ropeID, label: "Rope", profileID: profileID, universe: 0, address: RopeRig.address, group: RopeRig.group)
        var patch = Patch(fixtures: [rope], customProfiles: custom, layout: RigLayout(groups: [group]))
        patch.setConfirmed(confirmed, library: library)
        return patch
    }

    /// A scene that keeps every group at `color`, steady.
    private func steady(_ color: SceneRGB) -> CustomScene {
        CustomScene(
            base: .pulse, colors: Array(repeating: color, count: 3),
            program: SceneProgram(tracks: [ProgramTrack(target: .all, floor: 1, peak: 1)]))
    }

    /// A started engine at master 1 playing steady red, with the rope mirrored into a recorder.
    /// No Art-Net node answers unless `node`; lights are asked for unless `requested` is false.
    private func makeRig(patch: Patch? = nil, requested: Bool = true, node: Bool = false, mirror: Bool = true) -> Rig {
        let transport = FakeTransport()
        let clock = ManualClock()
        let recorder = Recorder()
        let engine = LightEngine(
            tempo: ManualTempo(), transport: transport, interfaces: { [Fixture.lan] }, library: library, clock: { clock.now },
            runsTimer: false)
        engine.start()
        engine.setPatch(patch ?? ropePatch())
        engine.setMaster(1)
        engine.setScene(.pulse, look: steady(red), immediate: true)
        if node {
            engine.sync { transport.receive?(Fixture.pollReply(), .init(192, 168, 1, 50)) }
            engine.setArmed(true)
        } else if requested {
            engine.setOutputRequested(true)
        }
        if mirror { engine.setMirror(fixture: ropeID) { recorder.record($0) } }
        return Rig(engine: engine, transport: transport, clock: clock, recorder: recorder)
    }

    /// Runs one frame and returns what the sink got from it.
    private func step(_ rig: Rig, file: StaticString = #filePath, line: UInt = #line) -> RGB8? {
        let before = rig.recorder.count
        rig.engine.stepForTesting()
        XCTAssertEqual(rig.recorder.count, before + 1, "one frame, one colour", file: file, line: line)
        return rig.recorder.last
    }

    private func snapshot(_ rig: Rig) -> EngineSnapshot {
        var state = EngineSnapshot()
        rig.engine.onSnapshot = { state = $0 }
        rig.engine.stepForTesting()
        rig.engine.onSnapshot = nil
        return state
    }

    /// Runs one frame and returns the three bytes at `address` from the Art-Net packet it sent.
    private func wire(_ rig: Rig, address: Int = RopeRig.address, file: StaticString = #filePath, line: UInt = #line) -> RGB8? {
        let before = rig.engine.sync { rig.transport.dmxPackets.count }
        rig.engine.stepForTesting()
        let packets = rig.engine.sync { Array(rig.transport.dmxPackets.dropFirst(before)) }
        guard let packet = packets.last else {
            XCTFail("the frame sent no DMX", file: file, line: line)
            return nil
        }
        let universe = Array(packet.bytes.suffix(ArtNet.dmxSlots))
        return RGB8(r: universe[address - 1], g: universe[address], b: universe[address + 1])
    }

    // MARK: Lights wanted

    func testLightsOnWithoutAnyDMXInterfaceGivesTheSceneColour() {
        let rig = makeRig()
        XCTAssertEqual(step(rig), fullRed)
        XCTAssertEqual(step(rig), fullRed)
        let state = snapshot(rig)
        XCTAssertTrue(state.outputRequested)
        XCTAssertFalse(state.armed, "no node was ever seen: nothing is armed")
        XCTAssertFalse(state.sending)
        XCTAssertTrue(rig.engine.sync { rig.transport.dmxPackets.isEmpty }, "and no DMX left the Mac")
    }

    func testWithoutLightsOnTheMirrorIsBlack() {
        let rig = makeRig(requested: false)
        XCTAssertEqual(step(rig), .black)
        XCTAssertEqual(step(rig), .black)
        let state = snapshot(rig)
        XCTAssertFalse(state.outputRequested)
        XCTAssertEqual(state.fixtures.first?.rgb.first, LightColor(1, 0, 0), "the preview still shows the scene")
    }

    func testSwitchingLightsOffGoesBlack() {
        let rig = makeRig()
        XCTAssertEqual(step(rig), fullRed)
        rig.engine.setOutputRequested(false)
        XCTAssertEqual(step(rig), .black)
        rig.engine.setOutputRequested(true)
        XCTAssertEqual(step(rig), fullRed)
    }

    func testAnUnconfirmedPatchIsBlack() {
        let rig = makeRig(patch: ropePatch(confirmed: false))
        XCTAssertEqual(step(rig), .black)
        XCTAssertTrue(snapshot(rig).outputRequested, "asked for, but the patch was never confirmed on the lights")
        XCTAssertEqual(snapshot(rig).readiness, .notConfirmed)
    }

    func testAPatchWithIssuesIsBlack() {
        var patch = ropePatch()
        patch.fixtures.append(
            PatchedFixture(label: "On top", profileID: "generic.rgb3", universe: 0, address: RopeRig.address + 1, group: RopeRig.group))
        patch.setConfirmed(true, library: library)
        let rig = makeRig(patch: patch)
        XCTAssertEqual(step(rig), .black, "two lights on the same channels: nothing is sent, nothing is mirrored")
        XCTAssertTrue(snapshot(rig).isDemo)
    }

    func testANewPatchGoesBlackUntilLightsAreAskedForAgain() {
        let rig = makeRig()
        XCTAssertEqual(step(rig), fullRed)
        rig.engine.setPatch(ropePatch())
        XCTAssertEqual(step(rig), .black, "a patch change switches the lights off")
        rig.engine.setOutputRequested(true)
        XCTAssertEqual(step(rig), fullRed, "the same light is found again in the new patch")
    }

    // MARK: Blackout, master, Stop

    func testBlackoutWinsAndGivesTheColourBack() {
        let rig = makeRig()
        XCTAssertEqual(step(rig), fullRed)
        rig.engine.setBlackout(true)
        XCTAssertEqual(rig.engine.sync { rig.recorder.last }, .black, "blackout renders at once")
        XCTAssertEqual(step(rig), .black)
        XCTAssertEqual(step(rig), .black)
        rig.engine.setBlackout(false)
        XCTAssertEqual(step(rig), fullRed)
    }

    func testTheMasterDimsTheMirror() {
        let rig = makeRig()
        rig.engine.setMaster(0.5)
        XCTAssertEqual(step(rig), RGB8(r: 128, g: 0, b: 0))
        rig.engine.setMaster(0)
        XCTAssertEqual(step(rig), .black)
        rig.engine.setMaster(1)
        XCTAssertEqual(step(rig), fullRed)
    }

    func testTheGroupFaderAndMuteReachTheMirror() {
        let rig = makeRig()
        rig.engine.setLevel(group: RopeRig.group, 0)
        XCTAssertEqual(step(rig), .black)
        rig.engine.setLevel(group: RopeRig.group, 1)
        XCTAssertEqual(step(rig), fullRed)
        rig.engine.setGroupMute(true, for: RopeRig.group)
        XCTAssertEqual(step(rig), .black)
        rig.engine.setGroupMute(false, for: RopeRig.group)
        rig.engine.setGroupColor(LightColor(0, 0, 1), for: RopeRig.group)
        XCTAssertEqual(step(rig), RGB8(r: 0, g: 0, b: 255), "a colour override is mirrored too")
    }

    func testStopIsBlack() {
        let rig = makeRig()
        XCTAssertEqual(step(rig), fullRed)
        rig.engine.stopNow()
        XCTAssertEqual(step(rig), .black)
        XCTAssertTrue(snapshot(rig).outputRequested, "Stop darkens the show; the lights stay on")
        rig.engine.setScene(.pulse, look: steady(red), immediate: true)
        XCTAssertEqual(step(rig), fullRed)
    }

    // MARK: Which light

    func testALightThatIsNotInThePatchIsBlackEveryFrame() {
        let rig = makeRig(mirror: false)
        rig.engine.setMirror(fixture: UUID()) { [recorder = rig.recorder] in recorder.record($0) }
        for _ in 0..<3 { XCTAssertEqual(step(rig), .black) }
        rig.engine.setMirror(fixture: nil) { [recorder = rig.recorder] in recorder.record($0) }
        for _ in 0..<3 { XCTAssertEqual(step(rig), .black, "no light chosen") }
        rig.engine.setMirror(fixture: ropeID) { [recorder = rig.recorder] in recorder.record($0) }
        XCTAssertEqual(step(rig), fullRed)
    }

    func testWithoutASinkNothingIsCalled() {
        let rig = makeRig()
        XCTAssertEqual(step(rig), fullRed)
        rig.engine.setMirror(fixture: ropeID, sink: nil)
        let before = rig.recorder.count
        for _ in 0..<5 { rig.engine.stepForTesting() }
        rig.engine.setBlackout(true)
        rig.engine.suspend()
        rig.engine.shutdown()
        XCTAssertEqual(rig.recorder.count, before, "a sink that was taken away is never called again")
    }

    func testSettingTheMirrorCallsNothingByItself() {
        let rig = makeRig(mirror: false)
        rig.engine.stepForTesting()
        rig.engine.setMirror(fixture: ropeID) { [recorder = rig.recorder] in recorder.record($0) }
        XCTAssertEqual(rig.engine.sync { rig.recorder.count }, 0, "the first colour comes with the next frame")
        XCTAssertEqual(step(rig), fullRed)
    }

    func testOfTwoLightsTheChosenOneIsMirrored() {
        let other = UUID()
        var patch = Patch(fixtures: [
            PatchedFixture(id: ropeID, label: "Rope", profileID: "generic.rgb3", universe: 0, address: RopeRig.address, role: .left),
            PatchedFixture(id: other, label: "Par", profileID: "generic.rgb3", universe: 0, address: 101, role: .right),
        ])
        patch.setConfirmed(true, library: library)
        let rig = makeRig(patch: patch)
        rig.engine.setGroupColor(LightColor(0, 1, 0), for: .left)
        rig.engine.setGroupColor(LightColor(0, 0, 1), for: .right)
        XCTAssertEqual(step(rig), RGB8(r: 0, g: 255, b: 0))
        rig.engine.setMirror(fixture: other) { [recorder = rig.recorder] in recorder.record($0) }
        XCTAssertEqual(step(rig), RGB8(r: 0, g: 0, b: 255))
        rig.engine.setGroupMute(true, for: .right)
        XCTAssertEqual(step(rig), .black, "only its own group counts")
        rig.engine.setMirror(fixture: ropeID) { [recorder = rig.recorder] in recorder.record($0) }
        XCTAssertEqual(step(rig), RGB8(r: 0, g: 255, b: 0))
    }

    func testTheChosenLightIsFoundAgainWhenThePatchOrderChanges() {
        let other = UUID()
        func patch(ropeFirst: Bool) -> Patch {
            let rope = PatchedFixture(
                id: ropeID, label: "Rope", profileID: "generic.rgb3", universe: 0, address: RopeRig.address, role: .right)
            let par = PatchedFixture(id: other, label: "Par", profileID: "generic.rgb3", universe: 0, address: 101, role: .left)
            var p = Patch(fixtures: ropeFirst ? [rope, par] : [par, rope])
            p.setConfirmed(true, library: library)
            return p
        }
        let rig = makeRig(patch: patch(ropeFirst: true))
        rig.engine.setGroupColor(LightColor(0, 0, 1), for: .right)
        rig.engine.setGroupColor(LightColor(0, 1, 0), for: .left)
        XCTAssertEqual(step(rig), RGB8(r: 0, g: 0, b: 255))
        rig.engine.setPatch(patch(ropeFirst: false))
        rig.engine.setOutputRequested(true)
        XCTAssertEqual(step(rig), RGB8(r: 0, g: 0, b: 255), "still the rope, wherever it stands in the list")
    }

    func testAFixtureDimmerCountsAndWhiteIsIgnored() {
        // Dimmer + RGB: the colour is what the light shows, dimmer applied, like the stage preview.
        let dimmed = makeRig(patch: ropePatch(profileID: "generic.drgb4"))
        dimmed.engine.setMaster(0.5)
        let shown = snapshot(dimmed).fixtures.first?.rgb.first
        XCTAssertNotNil(shown)
        let color = step(dimmed)
        XCTAssertEqual(color, shown.map { RGB8(red: $0.r, green: $0.g, blue: $0.b) })
        XCTAssertEqual(Double(color?.r ?? 0), 128, accuracy: 1, "half, not the full red of the colour channel")
        XCTAssertEqual(color?.g, 0)

        // A light with only a white channel has no colour to mirror.
        let white = FixtureProfile(id: "test.white1", name: "White", mode: "1 CH", notes: "", channels: [.init(.white)])
        let rig = makeRig(patch: ropePatch(profileID: white.id, custom: [white]))
        XCTAssertEqual(step(rig), .black)
        XCTAssertFalse(snapshot(rig).isDemo, "the light is in the shown patch; it just has no colour")
    }

    // MARK: The wire

    func testTheMirrorIsTheColourComposedForDMX() {
        let rig = makeRig(node: true)
        XCTAssertEqual(wire(rig), fullRed)
        XCTAssertEqual(rig.recorder.last, fullRed)
        XCTAssertTrue(snapshot(rig).sending)

        for master in [0.5, 0.33, 0.004, 0.9] {
            rig.engine.setMaster(master)
            let sent = wire(rig)
            XCTAssertNotNil(sent)
            XCTAssertEqual(rig.recorder.last, sent, "master \(master): the same bytes as addresses 35–37")
        }
        rig.engine.setMaster(1)
        rig.engine.setGroupColor(LightColor(0.2, 0.6, 1), for: RopeRig.group)
        let sent = wire(rig)
        XCTAssertEqual(rig.recorder.last, sent)
        XCTAssertNotEqual(sent, fullRed)

        rig.engine.setBlackout(true)
        XCTAssertEqual(wire(rig), .black)
        XCTAssertEqual(rig.recorder.last, .black)
    }

    // MARK: Sleep and quit

    func testShutdownEndsOnBlack() {
        let rig = makeRig()
        XCTAssertEqual(step(rig), fullRed)
        rig.engine.shutdown()
        XCTAssertEqual(rig.recorder.last, .black)
        XCTAssertEqual(rig.recorder.all.suffix(2), [fullRed, .black], "black once")
    }

    func testSleepGoesBlackOnceAndWakeBringsTheColourBack() {
        let rig = makeRig()
        XCTAssertEqual(step(rig), fullRed)
        let before = rig.recorder.count
        rig.engine.suspend()
        XCTAssertEqual(rig.engine.sync { rig.recorder.count }, before + 1, "black once, when the engine stops")
        XCTAssertEqual(rig.recorder.last, .black)
        XCTAssertEqual(step(rig), .black, "a frame rendered while asleep stays black")
        rig.engine.resume()
        XCTAssertEqual(rig.engine.sync { rig.recorder.count }, before + 2, "waking calls nothing by itself")
        XCTAssertEqual(step(rig), fullRed, "the lights were on before sleep: the first frame after wake has the colour")
    }

    func testTheSinkIsCalledExactlyOncePerFrame() {
        let rig = makeRig()
        for n in 1...30 {
            rig.engine.stepForTesting()
            XCTAssertEqual(rig.recorder.count, n)
        }
        XCTAssertEqual(rig.recorder.all, Array(repeating: fullRed, count: 30))
    }
}
