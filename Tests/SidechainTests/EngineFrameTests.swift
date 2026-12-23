import XCTest
@testable import SidechainOutput
@testable import SidechainTempo
@testable import SidechainCore
@testable import SidechainEngine

/// The 30 Hz frame: one tempo capture and one readiness per frame, cached patch data, and the
/// output part of the snapshot refreshed at a low rate but right away when something changes.
final class EngineFrameTests: XCTestCase {
    /// Each capture is a new instant: the beat counts captures and Link peers come and go.
    private final class CountingTempo: TempoSource {
        var captures = 0
        func capture() -> TempoSnapshot {
            captures += 1
            return TempoSnapshot(bpm: 120, beat: Double(captures), phase: 0, peers: captures % 2)
        }
        func setTempo(_ bpm: Double) {}
        func setStartStopSync(_ enabled: Bool) {}
    }

    private func makeEngine(
        tempo: TempoSource? = nil, patch: Patch? = nil, start: Bool = true
    ) -> (LightEngine, FakeOutput, ManualClock) {
        let output = FakeOutput()
        let clock = ManualClock()
        let engine = LightEngine(
            tempo: tempo ?? LocalTempoClock(bpm: 120, now: { clock.now }), output: output, clock: { clock.now }, runsTimer: false)
        if start { engine.start() }
        if let patch { engine.setPatch(patch) }
        engine.setMaster(1)
        return (engine, output, clock)
    }

    private func confirmed(_ fixtures: [PatchedFixture]) -> Patch {
        var patch = Patch(fixtures: fixtures)
        patch.setConfirmed(true, library: ProfileLibrary())
        return patch
    }

    private func onePatch() -> Patch {
        confirmed([.init(label: "A", profileID: "generic.rgb3", universe: 0, address: 1)])
    }

    private func state(_ engine: LightEngine) -> EngineSnapshot {
        var snapshot = EngineSnapshot()
        engine.onSnapshot = { snapshot = $0 }
        engine.stepForTesting()
        return snapshot
    }

    func testOneTempoCapturePerFrameAndTheSnapshotDescribesIt() {
        let tempo = CountingTempo()
        let (engine, _, _) = makeEngine(tempo: tempo, patch: onePatch())
        for _ in 0..<4 {
            let before = engine.sync { tempo.captures }
            let s = state(engine)
            XCTAssertEqual(engine.sync { tempo.captures } - before, 1, "one capture per frame")
            XCTAssertEqual(s.tempo.beat, Double(before + 1), "the snapshot shows the frame's tempo")
            XCTAssertEqual(s.gridTrusted, s.tempo.peers > 0, "grid trust comes from the same capture")
        }
    }

    func testSnapshotReadinessMatchesTheFrameTarget() {
        let (engine, output, _) = makeEngine(patch: onePatch())
        engine.setArmed(true)
        let live = state(engine)
        XCTAssertEqual(live.readiness, .ready)
        XCTAssertEqual(live.output.target?.endpoint, "/dev/fake")
        XCTAssertEqual(live.output.target?.universes, [PortAddress(0)!])
        XCTAssertTrue(live.isLive)
        engine.sync { output.connected = false }
        let lost = state(engine)
        XCTAssertEqual(lost.readiness, .noDevice)
        XCTAssertNil(lost.output.target, "readiness and target come from the same lookup")
        XCTAssertFalse(lost.armed)
        XCTAssertTrue(lost.outputRequested)
    }

    func testOutputStatusIsThrottledButFollowsChangesAtOnce() {
        let (engine, output, clock) = makeEngine(patch: onePatch())
        engine.setArmed(true)
        XCTAssertEqual(state(engine).output.diagnosis, [])
        let built = engine.sync { output.diagnoses }
        for _ in 0..<5 {
            clock.now += 1 / 30
            _ = state(engine)
        }
        XCTAssertEqual(engine.sync { output.diagnoses }, built, "the diagnosis is not rebuilt every frame")

        engine.sync { output.sendRefusal = "write failed" }
        let failing = state(engine)
        XCTAssertEqual(failing.output.sendError, "write failed", "an error is shown at once")
        XCTAssertEqual(failing.output.diagnosis, ["write failed"])
        let afterError = engine.sync { output.diagnoses }
        XCTAssertEqual(afterError, built + 1)

        clock.now += LightEngine.outputRefreshInterval
        _ = state(engine)
        XCTAssertEqual(engine.sync { output.diagnoses }, afterError + 1, "and still at a low rate on its own")
    }

    func testOutputStatusFollowsDriverChangeAndOpenErrors() {
        let (engine, _, clock) = makeEngine(patch: onePatch())
        XCTAssertEqual(state(engine).output.target?.endpoint, "/dev/fake")
        let other = FakeOutput(id: "other")
        engine.useOutputDriver(other.driverID, registry: other.registry)
        let changed = state(engine)
        XCTAssertEqual(engine.outputDriverID, "other")
        XCTAssertEqual(changed.output.target?.endpoint, "/dev/other", "the new driver's status is shown at once")

        engine.shutdown()
        engine.sync { other.refusal = "No cable" }
        engine.start()
        XCTAssertEqual(state(engine).output.openError, "No cable")
        engine.sync { other.refusal = nil }
        clock.now += other.reopenInterval + 0.1
        XCTAssertNil(state(engine).output.openError, "a reopened output clears the error")
    }

    func testAnOutputThatWasNeverOpenedSaysSo() {
        let (engine, _, _) = makeEngine(patch: onePatch(), start: false)
        XCTAssertEqual(state(engine).readiness, .outputUnavailable("Output closed"))
    }

    func testVisualsKeepTheirOrderIdsAndStatus() {
        let left = PatchedFixture(label: "L", profileID: "generic.rgb3", universe: 0, address: 4, role: .left)
        let right = PatchedFixture(label: "R1", profileID: "generic.rgb3", universe: 0, address: 1, role: .right)
        let right2 = PatchedFixture(label: "R2", profileID: "generic.rgb3", universe: 0, address: 7, role: .right)
        let (engine, _, _) = makeEngine(patch: confirmed([right, left, right2]))
        let off = state(engine)
        XCTAssertFalse(off.isDemo)
        XCTAssertEqual(off.fixtures.map(\.id), [left.id.uuidString, "preview-center", right.id.uuidString, right2.id.uuidString])
        XCTAssertEqual(off.fixtures.map(\.label), ["L", "TRI 380 · center", "R1", "R2"])
        XCTAssertEqual(off.fixtures.map(\.role), [.left, .center, .right, .right])
        XCTAssertEqual(off.fixtures.map(\.address), [4, 24, 1, 7])
        XCTAssertEqual(off.fixtures.map(\.status), [.off, .previewOnly, .off, .off])
        XCTAssertEqual(off.fixtures[0].profileID, "generic.rgb3")
        XCTAssertEqual(off.fixtures[1].profileID, "varytec.tri380.25")
        XCTAssertEqual(off.fixtures[1].rgb.count, 6, "the shadow fixture keeps its resolved profile")

        engine.setArmed(true)
        let live = state(engine)
        XCTAssertEqual(live.fixtures.map(\.status), [.live, .previewOnly, .live, .live])
        XCTAssertEqual(live.fixtures.map(\.id), off.fixtures.map(\.id))
    }

    func testVisualsFollowPatchChanges() {
        let (engine, _, _) = makeEngine(patch: nil)
        let demo = state(engine)
        XCTAssertTrue(demo.isDemo)
        XCTAssertEqual(demo.fixtures.map(\.id), ["preview-left", "preview-center", "preview-right"])
        XCTAssertTrue(demo.fixtures.allSatisfy { $0.status == .previewOnly })

        let center = PatchedFixture(label: "C", profileID: "generic.rgbw4", universe: 0, address: 1, role: .center)
        engine.setPatch(confirmed([center]))
        let patched = state(engine)
        XCTAssertEqual(patched.fixtures.map(\.id), ["preview-left", center.id.uuidString, "preview-right"])
        XCTAssertEqual(patched.fixtures[1].profileID, "generic.rgbw4")

        // An invalid patch is not shown: back to the full preview rig.
        engine.setPatch(Patch(fixtures: [.init(label: "X", profileID: "no.such.profile", universe: 0, address: 1)]))
        let invalid = state(engine)
        XCTAssertTrue(invalid.isDemo)
        XCTAssertEqual(invalid.fixtures.map(\.id), ["preview-left", "preview-center", "preview-right"])
    }
}
