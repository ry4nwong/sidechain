import XCTest
@testable import RaysOutput
@testable import RaysTempo
@testable import RaysCore
@testable import RaysEngine

/// The "Laser only" ready-made rig: one L2600 in 34-channel mode, alone on the stage.
final class LaserRigTests: XCTestCase {
    /// The library the app runs with: the built-in profiles plus the bundled `Profiles/`.
    private let library: ProfileLibrary = {
        let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Profiles", isDirectory: true)
        return ProfileLibrary(extra: ProfileLibrary.loadProfiles(in: directory).profiles)
    }()

    func testThePatchIsOneLaserAtAddressOneInItsOwnCentredGroup() throws {
        let patch = LaserRig.laserOnlyPatch()
        XCTAssertEqual(patch.fixtures.count, 1)
        let laser = try XCTUnwrap(patch.fixtures.first)
        XCTAssertEqual(laser.label, "Laser")
        XCTAssertEqual(laser.profileID, "ehaho.l2600-34ch")
        XCTAssertEqual(laser.address, 1)
        XCTAssertEqual(laser.universe, VarytecRig.tri180Test().fixtures[0].universe, "same universe as the other ready-made rigs")
        XCTAssertEqual(laser.group, RigGroupID("laser"))
        XCTAssertNil(laser.role)
        XCTAssertEqual(LaserRig.laserOnlyPatch(universe: 0).fixtures[0].universe, 0)

        let layout = try XCTUnwrap(patch.layout)
        XCTAssertEqual(layout.groups.count, 1)
        XCTAssertFalse(layout.isClassic)
        XCTAssertEqual(layout.groups[0].id, RigGroupID("laser"))
        XCTAssertEqual(layout.groups[0].name, "Laser")
        XCTAssertEqual(layout.groups[0].shape, .laser)
        XCTAssertEqual(layout.groups[0].position, StagePoint(x: 0.5, y: 0.5))
        XCTAssertNil(patch.confirmedFingerprint, "the user still confirms it on the real unit")
        XCTAssertTrue(patch.customProfiles.isEmpty)
    }

    func testThePatchValidatesAgainstTheBundledLibrary() throws {
        let patch = LaserRig.laserOnlyPatch()
        XCTAssertEqual(patch.validate(library: library), [])
        let profile = try XCTUnwrap(library.profile(id: LaserRig.profileID))
        XCTAssertEqual(profile.footprint, 34)
        XCTAssertTrue(profile.hasControls)
        XCTAssertNotNil(profile.laser)
    }

    func testTheRigShowsOnlyTheLaser() {
        let rig = PatchRig(patch: LaserRig.laserOnlyPatch(), library: library)
        XCTAssertFalse(rig.isClassic)
        XCTAssertEqual(rig.layout.groups.map(\.id), [LaserRig.group])
        XCTAssertEqual(rig.fixtureGroups, [0])
        XCTAssertEqual(rig.fixturePositions, [StagePoint(x: 0.5, y: 0.5)])
        XCTAssertTrue(rig.shadow(occupied: true).patch.fixtures.isEmpty, "no preview-only light next to the laser")
        XCTAssertEqual(rig.black.groups.count, 1)
        XCTAssertEqual(rig.black.groups[0].light.rgb.count, 1, "the scene's colour and brightness reach the laser's group")
        XCTAssertEqual(rig.black.groups[0].light.cob.count, 0)
    }

    /// The engine draws exactly one light for the saved patch: the laser, with its bytes for the stage.
    func testTheEngineShowsOneLaserAndNothingElse() {
        let transport = FakeTransport()
        let clock = ManualClock()
        let engine = LightEngine(
            tempo: LocalTempoClock(bpm: 120, now: { clock.now }), transport: transport, interfaces: { [Fixture.lan] },
            library: library, clock: { clock.now }, runsTimer: false)
        engine.start()
        engine.setPatch(LaserRig.laserOnlyPatch())
        var state = EngineSnapshot()
        engine.onSnapshot = { state = $0 }
        engine.stepForTesting()
        engine.onSnapshot = nil
        XCTAssertFalse(state.isDemo)
        XCTAssertTrue(state.freeLayout)
        XCTAssertEqual(state.fixtures.count, 1)
        XCTAssertEqual(state.fixtures.first?.status, .off)
        XCTAssertEqual(state.fixtures.first?.appearance?.kind, .laser)
        XCTAssertEqual(state.fixtures.first?.channels.count, 34)
        XCTAssertEqual(state.fixtures.first?.group, LaserRig.group)
    }

    func testThePatchSurvivesSavingAndLoading() throws {
        let patch = LaserRig.laserOnlyPatch()
        let decoded = try JSONDecoder().decode(Patch.self, from: JSONEncoder().encode(patch))
        XCTAssertEqual(decoded, patch)
    }

    func testThePresetRowSaysHowToSetTheUnit() {
        XCTAssertFalse(LaserRig.laserOnlyTitle.isEmpty)
        let lines = LaserRig.laserOnlyInstructions
        XCTAssertFalse(lines.isEmpty)
        XCTAssertTrue(lines.contains { $0.contains("34") }, "the 34-channel mode")
        XCTAssertTrue(lines.contains { $0.contains("A001") }, "the address as the display shows it")
    }
}
