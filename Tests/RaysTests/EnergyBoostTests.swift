import XCTest
@testable import RaysOutput
@testable import RaysTempo
@testable import RaysCore
@testable import RaysControl
@testable import RaysEngine

/// "Energy boost": the boost the Listen beat source adds on top of the Energy fader.
/// The laser's "follows Energy" channel is the probe: its byte is the engine's smoothed Energy.
final class EnergyBoostTests: XCTestCase {
    private static let laserID = "ehaho.l2600-34ch"

    private static let laser: FixtureProfile = {
        let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Profiles", isDirectory: true)
        return ProfileLibrary.loadProfiles(in: directory).profiles.first { $0.id == laserID }!
    }()

    /// A tempo that stands still (120 BPM, no Link peers): only Energy moves in these tests.
    private final class StillTempo: TempoSource {
        func capture() -> TempoSnapshot { TempoSnapshot(bpm: 120, beat: 0, phase: 0) }
        func setTempo(_ bpm: Double) {}
        func setStartStopSync(_ enabled: Bool) {}
    }

    private struct Rig {
        var engine: LightEngine
        var transport: FakeTransport
        var clock: ManualClock
    }

    /// Channel 6 (rotation) follows Energy from byte 0 to byte 200: the byte is Energy × 200.
    private static let probeChannel = 6
    private static let probeTop = 200.0

    /// A started, armed engine at master 1: the laser at address 1 and an RGB light at 101,
    /// playing the Pulse scene, with the Energy fader at `energy` and already settled there.
    private func makeRig(energy: Double) -> Rig {
        let library = ProfileLibrary(extra: [Self.laser])
        let transport = FakeTransport()
        let clock = ManualClock()
        let engine = LightEngine(
            tempo: StillTempo(), transport: transport, interfaces: { [Fixture.lan] }, library: library, clock: { clock.now },
            runsTimer: false)
        engine.start()
        var patch = Patch(fixtures: [
            PatchedFixture(label: "Laser", profileID: Self.laserID, universe: 0, address: 1, role: .center),
            PatchedFixture(label: "Par", profileID: "generic.rgb3", universe: 0, address: 101, role: .left),
        ])
        patch.setConfirmed(true, library: library)
        engine.setPatch(patch)
        engine.setMaster(1)
        engine.sync { transport.receive?(Fixture.pollReply(), .init(192, 168, 1, 50)) }
        engine.setScene(.pulse, immediate: true)
        engine.setLaserLook(
            LaserLook(name: "Probe", gate: .always, controls: [Self.probeChannel: .energy(low: 0, high: UInt8(Self.probeTop))]))
        engine.setEnergy(energy)
        engine.setArmed(true)
        let rig = Rig(engine: engine, transport: transport, clock: clock)
        engine.stepForTesting()
        settle(rig)
        return rig
    }

    /// Lets the smoothing finish (20 time constants); the node keeps answering polls.
    private func settle(_ rig: Rig) {
        for _ in 0..<8 {
            rig.clock.now += 1
            rig.engine.sync { rig.transport.receive?(Fixture.pollReply(), .init(192, 168, 1, 50)) }
            rig.engine.stepForTesting()
        }
    }

    private func wait(_ rig: Rig, seconds: TimeInterval) {
        rig.clock.now += seconds
        rig.engine.sync { rig.transport.receive?(Fixture.pollReply(), .init(192, 168, 1, 50)) }
    }

    /// Runs one frame and returns the 512 DMX slots it sent.
    private func universe(_ rig: Rig, file: StaticString = #filePath, line: UInt = #line) -> [UInt8] {
        let before = rig.engine.sync { rig.transport.dmxPackets.count }
        rig.engine.stepForTesting()
        let packets = rig.engine.sync { Array(rig.transport.dmxPackets.dropFirst(before)) }
        guard let packet = packets.last else {
            XCTFail("the frame sent no DMX", file: file, line: line)
            return []
        }
        return Array(packet.bytes.suffix(ArtNet.dmxSlots))
    }

    /// The Energy the engine rendered the frame with, read back from the laser's probe channel.
    private func renderedEnergy(_ rig: Rig, file: StaticString = #filePath, line: UInt = #line) -> Double {
        let bytes = universe(rig, file: file, line: line)
        guard bytes.count >= Self.probeChannel else { return .nan }
        return Double(bytes[Self.probeChannel - 1]) / Self.probeTop
    }

    private func snapshot(_ rig: Rig) -> EngineSnapshot {
        var state = EngineSnapshot()
        rig.engine.onSnapshot = { state = $0 }
        rig.engine.stepForTesting()
        rig.engine.onSnapshot = nil
        return state
    }

    func testBoostRaisesTheRenderedEnergyAndLeavesTheFaderAlone() {
        let rig = makeRig(energy: 0.3)
        XCTAssertEqual(renderedEnergy(rig), 0.3, accuracy: 0.006)
        XCTAssertEqual(snapshot(rig).energy, 0.3)

        rig.engine.setEnergyBoost(0.4)
        settle(rig)
        XCTAssertEqual(renderedEnergy(rig), 0.7, accuracy: 0.006, "fader 0.3 plus boost 0.4")
        XCTAssertEqual(snapshot(rig).energy, 0.3, "the fader on screen does not move")
    }

    func testBoostIsSmoothedLikeTheFader() {
        let rig = makeRig(energy: 0.2)
        rig.engine.setEnergyBoost(0.6)
        wait(rig, seconds: 0.1)
        let rising = renderedEnergy(rig)
        XCTAssertGreaterThan(rising, 0.25, "already on its way")
        XCTAssertLessThan(rising, 0.6, "but not there in a tenth of a second: \(rising)")
        // One time constant (0.4 s) covers 63 % of the step.
        wait(rig, seconds: 0.3)
        let expected = 0.2 + 0.6 * (1 - exp(-1.0))
        XCTAssertEqual(renderedEnergy(rig), expected, accuracy: 0.02)
    }

    func testFaderPlusBoostStopsAtFull() {
        let rig = makeRig(energy: 0.8)
        rig.engine.setEnergyBoost(0.9)
        settle(rig)
        XCTAssertEqual(renderedEnergy(rig), 1, accuracy: 0.006)
        XCTAssertEqual(snapshot(rig).energy, 0.8)

        // The boost itself is limited to 0…1, and a value that is not a number counts as none.
        rig.engine.setEnergy(0)
        rig.engine.setEnergyBoost(7)
        settle(rig)
        XCTAssertEqual(renderedEnergy(rig), 1, accuracy: 0.006)
        rig.engine.setEnergyBoost(-3)
        settle(rig)
        XCTAssertEqual(renderedEnergy(rig), 0, accuracy: 0.006)
        rig.engine.setEnergyBoost(0.5)
        rig.engine.setEnergyBoost(.nan)
        settle(rig)
        XCTAssertEqual(renderedEnergy(rig), 0, accuracy: 0.006)
    }

    func testZeroBoostRestoresTheFaderValue() {
        let rig = makeRig(energy: 0.35)
        let plain = universe(rig)
        rig.engine.setEnergyBoost(0.5)
        settle(rig)
        XCTAssertNotEqual(universe(rig), plain)
        rig.engine.setEnergyBoost(0)
        settle(rig)
        XCTAssertEqual(universe(rig), plain, "the same frame as before the boost")
        XCTAssertEqual(renderedEnergy(rig), 0.35, accuracy: 0.006)
    }

    func testBoostedFrameEqualsTheFrameOfAHigherFader() {
        // Lights and laser alike: fader 0.3 with boost 0.5 is rendered as fader 0.8.
        let boosted = makeRig(energy: 0.3)
        boosted.engine.setEnergyBoost(0.5)
        settle(boosted)
        let plain = makeRig(energy: 0.8)
        settle(plain)
        let a = universe(boosted), b = universe(plain)
        XCTAssertEqual(a.count, ArtNet.dmxSlots)
        XCTAssertEqual(a, b)
        XCTAssertEqual(snapshot(boosted).energy, 0.3)
        XCTAssertEqual(snapshot(plain).energy, 0.8)
    }

    func testTheLasersEnergyChannelRespondsToTheBoost() {
        // A look with a channel that follows Energy; the music alone moves it. (No starter look has
        // one any more: on the real unit there is nothing a higher value would speed up.)
        let rig = makeRig(energy: 0.2)
        let drop = LaserLook(name: "Follows Energy", gate: .always, controls: [5: .energy(low: 20, high: 120)])
        let driven = drop.controls.compactMap { entry -> (channel: Int, low: UInt8, high: UInt8)? in
            if case .energy(let low, let high) = entry.value, low != high { return (entry.key, low, high) }
            return nil
        }
        guard let control = driven.first else { return XCTFail("the look has no channel that follows Energy") }
        rig.engine.setLaserLook(drop)
        settle(rig)
        let quiet = Int(universe(rig)[control.channel - 1])
        rig.engine.setEnergyBoost(0.8)
        settle(rig)
        let loud = Int(universe(rig)[control.channel - 1])
        XCTAssertEqual(loud, Int(control.high), accuracy: 1, "fader 0.2 plus boost 0.8 is full Energy")
        XCTAssertNotEqual(quiet, loud)
        rig.engine.setEnergyBoost(0)
        settle(rig)
        XCTAssertEqual(Int(universe(rig)[control.channel - 1]), quiet)
    }

    func testBoostSurvivesAFaderMoveAndAScenePreview() {
        let rig = makeRig(energy: 0.1)
        rig.engine.setEnergyBoost(0.3)
        rig.engine.setEnergy(0.5)
        settle(rig)
        XCTAssertEqual(renderedEnergy(rig), 0.8, accuracy: 0.006)
        // The editor's preview restores the fader it found; the music keeps pushing on top.
        rig.engine.beginScenePreview()
        rig.engine.setEnergy(0.2)
        settle(rig)
        XCTAssertEqual(renderedEnergy(rig), 0.5, accuracy: 0.006)
        rig.engine.finishScenePreview(restore: true)
        settle(rig)
        XCTAssertEqual(renderedEnergy(rig), 0.8, accuracy: 0.006)
        XCTAssertEqual(snapshot(rig).energy, 0.5)
    }
}
