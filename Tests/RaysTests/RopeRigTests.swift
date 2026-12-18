import CoreGraphics
import XCTest
@testable import RaysOutput
@testable import RaysTempo
@testable import RaysCore
@testable import RaysEngine

/// The rope's ready-made rigs: "Rope only" and "Laser + rope". One RGB light at address 35 in a group of
/// its own, alone or next to the L2600 of `LaserRig`.
final class RopeRigTests: XCTestCase {
    /// The library the app runs with: the built-in profiles plus the bundled `Profiles/`.
    private let library: ProfileLibrary = {
        let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Profiles", isDirectory: true)
        return ProfileLibrary(extra: ProfileLibrary.loadProfiles(in: directory).profiles)
    }()

    /// Stage sizes the app really shows: the compact live stage, lower and taller ones, the scene
    /// editor's, a large window.
    private let stageSizes = [
        CGSize(width: 1296, height: 370), CGSize(width: 1296, height: 240), CGSize(width: 1296, height: 460),
        CGSize(width: 760, height: 330), CGSize(width: 1700, height: 700),
    ]

    /// The stage as the preview lays it out for a patch: every light drawn from its profile at its position.
    private func stage(_ patch: Patch, size: CGSize) throws -> StageLayout {
        let rig = PatchRig(patch: patch, library: library)
        let specs = try zip(patch.fixtures, rig.fixturePositions).map { fixture, position -> StageFixtureSpec in
            var spec = StageFixtureSpec(profile: try XCTUnwrap(library.profile(id: fixture.profileID)))
            spec.position = position
            return spec
        }
        return StageLayout(size: size, specs: specs)
    }

    func testTheConstantsOtherPartsRelyOnKeepTheirValues() {
        XCTAssertEqual(RopeRig.profileID, "community.generic.strip-rgb-3ch")
        XCTAssertEqual(RopeRig.group, RigGroupID("rope"))
        XCTAssertEqual(RopeRig.address, 35)
    }

    // MARK: The profile

    func testTheRopeProfileIsThreeColourChannelsDrawnAsAStrip() throws {
        let profile = try XCTUnwrap(library.profile(id: RopeRig.profileID))
        XCTAssertEqual(profile.channels.map(\.kind), [.red, .green, .blue])
        XCTAssertEqual(profile.footprint, 3)
        XCTAssertEqual(profile.rgbSegmentCount, 1)
        XCTAssertEqual(profile.cobCount, 0)
        XCTAssertFalse(profile.hasControls)
        XCTAssertNil(profile.laser)
        XCTAssertTrue(profile.isGeneric)
        XCTAssertFalse(profile.isVerified, "not tested on a decoder yet")
        XCTAssertEqual(profile.appearance.kind, .strip)
        XCTAssertEqual(profile.appearance, FixtureAppearance(kind: .strip))
        XCTAssertEqual(profile.problems, [])
    }

    /// A strip with a single zone is still a long thin row of pixels, all in the one colour.
    func testAOneZoneStripIsDrawnLongAndThin() throws {
        for size in stageSizes {
            let rope = try XCTUnwrap(try stage(RopeRig.ropeOnlyPatch(), size: size).fixtures.first)
            XCTAssertEqual(rope.kind, .strip)
            XCTAssertGreaterThan(rope.width, rope.height * 10, "\(size)")
            XCTAssertGreaterThanOrEqual(rope.facets.count, 12, "a row of pixels at \(size)")
            XCTAssertEqual(Set(rope.facets.map(\.segment)), [0], "every pixel shows the one colour")
            XCTAssertTrue(rope.facets.allSatisfy { $0.cob == nil })
            XCTAssertEqual(rope.center.x, size.width / 2, accuracy: 0.5, "centred at \(size)")
        }
    }

    // MARK: Rope only

    func testRopeOnlyIsOneRGBLightAtAddress35InItsOwnCentredGroup() throws {
        let patch = RopeRig.ropeOnlyPatch()
        XCTAssertEqual(patch.fixtures.count, 1)
        let rope = try XCTUnwrap(patch.fixtures.first)
        XCTAssertEqual(rope.label, "Rope")
        XCTAssertEqual(rope.profileID, "community.generic.strip-rgb-3ch")
        XCTAssertEqual(rope.address, 35)
        XCTAssertEqual(rope.universe, VarytecRig.tri180Test().fixtures[0].universe, "same universe as the other ready-made rigs")
        XCTAssertEqual(rope.group, RigGroupID("rope"))
        XCTAssertNil(rope.role)
        XCTAssertNil(rope.offset)

        let layout = try XCTUnwrap(patch.layout)
        XCTAssertEqual(layout.groups.count, 1)
        XCTAssertFalse(layout.isClassic)
        let group = layout.groups[0]
        XCTAssertEqual(group.id, RigGroupID("rope"))
        XCTAssertEqual(group.name, "Rope")
        XCTAssertEqual(group.shape, .strip)
        XCTAssertEqual(group.position, StagePoint(x: 0.5, y: 0.5))
        XCTAssertTrue(group.roles.contains("center"), "it follows the centre light of the built-in scenes")
        XCTAssertEqual(group.master, 1)
        XCTAssertNil(patch.confirmedFingerprint, "the user still confirms it on the real rope")
        XCTAssertTrue(patch.customProfiles.isEmpty)
    }

    // MARK: Laser + rope

    func testLaserAndRopeIsTheLaserOnlyRigPlusTheRopeBelowIt() throws {
        let patch = RopeRig.laserAndRopePatch()
        XCTAssertEqual(patch.fixtures.map(\.label), ["Laser", "Rope"])
        XCTAssertEqual(patch.fixtures.map(\.profileID), ["ehaho.l2600-34ch", "community.generic.strip-rgb-3ch"])
        XCTAssertEqual(patch.fixtures.map(\.address), [1, 35])
        XCTAssertEqual(patch.fixtures.map(\.group), [RigGroupID("laser"), RigGroupID("rope")])
        XCTAssertEqual(patch.fixtures.map(\.universe), [1, 1])
        XCTAssertTrue(patch.fixtures.allSatisfy { $0.role == nil && $0.offset == nil })
        XCTAssertEqual(Set(patch.fixtures.map(\.id)).count, 2)

        let layout = try XCTUnwrap(patch.layout)
        XCTAssertFalse(layout.isClassic)
        XCTAssertEqual(layout.groups.map(\.id), [LaserRig.group, RopeRig.group])
        let laserOnly = try XCTUnwrap(LaserRig.laserOnlyPatch().layout?.groups.first)
        XCTAssertEqual(layout.groups[0], laserOnly, "the laser's group is exactly the one of “Laser only”")

        let rope = layout.groups[1]
        XCTAssertEqual(rope.name, "Rope")
        XCTAssertEqual(rope.shape, .strip)
        XCTAssertTrue(rope.roles.contains("center"))
        XCTAssertEqual(rope.position.x, laserOnly.position.x, "the same place across the stage as the laser")
        XCTAssertGreaterThan(rope.position.y, laserOnly.position.y, "in front of the laser: drawn lower")
        XCTAssertLessThanOrEqual(rope.position.y, 1)
        XCTAssertEqual(RopeRig.ropeOnlyPatch().layout?.groups.first?.labelColor, rope.labelColor)
        XCTAssertNotEqual(rope.labelColor, laserOnly.labelColor, "the two groups are told apart by colour")
        XCTAssertNil(patch.confirmedFingerprint, "the user still confirms it on the real units")
        XCTAssertTrue(patch.customProfiles.isEmpty)
    }

    func testUniversesFollowTheParameter() {
        XCTAssertEqual(RopeRig.ropeOnlyPatch(universe: 0).fixtures.map(\.universe), [0])
        XCTAssertEqual(RopeRig.laserAndRopePatch(universe: 0).fixtures.map(\.universe), [0, 0])
        XCTAssertEqual(RopeRig.laserAndRopePatch(universe: 3).fixtures.map(\.universe), [3, 3])
        XCTAssertEqual(RopeRig.ropeOnlyPatch(universe: 0).fixtures.map(\.address), [35], "the address does not move")
        XCTAssertEqual(RopeRig.laserAndRopePatch(universe: 0).fixtures.map(\.address), [1, 35])
    }

    func testBothPatchesValidateAgainstTheBundledLibraryAndNoAddressIsShared() throws {
        for patch in [RopeRig.ropeOnlyPatch(), RopeRig.laserAndRopePatch()] {
            XCTAssertEqual(patch.validate(library: library), [])
            var used = Set<Int>()
            for fixture in patch.fixtures {
                let profile = try XCTUnwrap(library.profile(id: fixture.profileID))
                for channel in fixture.address..<(fixture.address + profile.footprint) {
                    XCTAssertTrue(used.insert(channel).inserted, "\(fixture.label) shares address \(channel)")
                }
            }
            XCTAssertLessThanOrEqual(used.max() ?? 0, 37, "the rope ends at 37")
        }
        // Right after the laser's 34 channels, so one decoder setting works with or without the laser.
        XCTAssertEqual(try XCTUnwrap(library.profile(id: LaserRig.profileID)).footprint + 1, RopeRig.address)
    }

    // MARK: The rig the engine renders

    func testRopeOnlyShowsOnlyTheRope() {
        let rig = PatchRig(patch: RopeRig.ropeOnlyPatch(), library: library)
        XCTAssertFalse(rig.isClassic)
        XCTAssertEqual(rig.layout.groups.map(\.id), [RopeRig.group])
        XCTAssertEqual(rig.fixtureGroups, [0])
        XCTAssertEqual(rig.fixturePositions, [StagePoint(x: 0.5, y: 0.5)])
        XCTAssertTrue(rig.shadow(occupied: true).patch.fixtures.isEmpty, "no preview-only light next to the rope")
        XCTAssertEqual(rig.black.groups.count, 1)
        XCTAssertEqual(rig.black.groups[0].light.rgb.count, 1, "one colour for the whole rope")
        XCTAssertEqual(rig.black.groups[0].light.cob.count, 0)
    }

    func testLaserAndRopeShowsOnlyTheTwoPatchedLights() throws {
        let patch = RopeRig.laserAndRopePatch()
        let rig = PatchRig(patch: patch, library: library)
        XCTAssertFalse(rig.isClassic)
        XCTAssertEqual(rig.layout.groups.map(\.id), [LaserRig.group, RopeRig.group])
        XCTAssertEqual(rig.fixtureGroups, [0, 1])
        XCTAssertEqual(rig.fixturePositions, try XCTUnwrap(patch.layout).groups.map(\.position))
        XCTAssertTrue(rig.shadow(occupied: true).patch.fixtures.isEmpty, "no preview-only light next to them")
        XCTAssertEqual(rig.black.groups.map(\.id), [LaserRig.group, RopeRig.group])
        let rope = rig.black.groups[1].light
        XCTAssertEqual(rope.rgb.count, 1, "one colour for the whole rope")
        XCTAssertEqual(rope.cob.count, 0)
        // The laser's group is sized as in “Laser only”.
        let laserOnly = PatchRig(patch: LaserRig.laserOnlyPatch(), library: library)
        XCTAssertEqual(rig.black.groups[0], laserOnly.black.groups[0])
    }

    /// The two groups stand at one place across the stage, so a scene treats the laser exactly as it does
    /// in “Laser only”: centre tracks reach both, and no left or right half exists to split them.
    func testTheRopeDoesNotChangeHowScenesReachTheLaser() {
        let both = PatchRig(patch: RopeRig.laserAndRopePatch(), library: library).spatial
        let laserOnly = PatchRig(patch: LaserRig.laserOnlyPatch(), library: library).spatial
        XCTAssertEqual(both.xPositions, 1)
        XCTAssertEqual(both.xPositions, laserOnly.xPositions)
        XCTAssertEqual(both.picks(.role(TrackTarget.centerRole)), [true, true])
        XCTAssertEqual(both.picks(.all), [true, true])
        XCTAssertEqual(both.picks(.role(TrackTarget.sideRole)), [false, false])
        XCTAssertEqual(both.picks(.half(.left)), [false, false])
        XCTAssertEqual(both.picks(.half(.right)), [false, false])
        XCTAssertEqual(both.picks(.half(.left)).first, laserOnly.picks(.half(.left)).first)
        XCTAssertEqual(both.picks(.groups([RopeRig.group])), [false, true], "a scene can still light the rope alone")
    }

    /// On the stage the rope is a line under the laser's housing: the two bodies never cover each other,
    /// the rope stays below the laser's beams and inside the view.
    func testTheRopeIsDrawnBelowTheLaserWithoutCoveringIt() throws {
        for size in stageSizes {
            let layout = try stage(RopeRig.laserAndRopePatch(), size: size)
            XCTAssertEqual(layout.fixtures.map(\.kind), [.laser, .strip])
            let laser = layout.fixtures[0], rope = layout.fixtures[1]
            let laserBottom = try XCTUnwrap(laser.outline.map(\.y).max())
            let ropeTop = try XCTUnwrap(rope.outline.map(\.y).min())
            let ropeBottom = try XCTUnwrap(rope.outline.map(\.y).max())
            XCTAssertGreaterThanOrEqual(ropeTop, laserBottom, "the rope starts where the laser ends at \(size)")
            XCTAssertLessThan(ropeTop - laserBottom, 6, "and sits right under it at \(size)")
            XCTAssertEqual(rope.center.x, laser.center.x, accuracy: 0.5, "centred under the laser at \(size)")
            XCTAssertGreaterThan(rope.width, laser.width, "the rope runs past the housing on both sides")
            XCTAssertGreaterThan(ropeTop, try XCTUnwrap(layout.laserSlot(at: 0)).rect.maxY, "below the beams at \(size)")
            XCTAssertLessThan(ropeBottom, size.height)
            XCTAssertLessThanOrEqual(rope.labelCenter.y + 7, size.height, "the rope's label fits at \(size)")
            XCTAssertGreaterThan(rope.labelCenter.y, laser.labelCenter.y, "the rope's label is under the laser's")
            // The laser's label is drawn 23 points under its housing, about 13 points high. Up to the height
            // of the compact live stage and the editor's the rope stays above it; on a taller stage the
            // rope is thicker and reaches into that label.
            if size.height <= 380 {
                XCTAssertLessThanOrEqual(ropeBottom, laser.labelCenter.y - 6.5, "the laser's label stays readable at \(size)")
            }
            // The laser is drawn exactly where “Laser only” draws it.
            let alone = try stage(LaserRig.laserOnlyPatch(), size: size).fixtures[0]
            XCTAssertEqual(laser.center.x, alone.center.x, accuracy: 0.001)
            XCTAssertEqual(laser.center.y, alone.center.y, accuracy: 0.001)
            XCTAssertEqual(layout.fixtureIndex(at: laser.center), 0)
            XCTAssertEqual(layout.fixtureIndex(at: rope.center), 1)
        }
    }

    /// The engine draws exactly the patched lights, the rope with its three bytes and its strip shape.
    func testTheEngineShowsTheLaserAndTheRope() {
        func snapshot(of patch: Patch) -> EngineSnapshot {
            let transport = FakeTransport()
            let clock = ManualClock()
            let engine = LightEngine(
                tempo: LocalTempoClock(bpm: 120, now: { clock.now }), transport: transport, interfaces: { [Fixture.lan] },
                library: library, clock: { clock.now }, runsTimer: false)
            engine.start()
            engine.setPatch(patch)
            var state = EngineSnapshot()
            engine.onSnapshot = { state = $0 }
            engine.stepForTesting()
            engine.onSnapshot = nil
            return state
        }

        let alone = snapshot(of: RopeRig.ropeOnlyPatch())
        XCTAssertFalse(alone.isDemo)
        XCTAssertTrue(alone.freeLayout)
        XCTAssertEqual(alone.fixtures.count, 1)
        XCTAssertEqual(alone.fixtures.first?.status, .off)
        XCTAssertEqual(alone.fixtures.first?.appearance?.kind, .strip)
        XCTAssertEqual(alone.fixtures.first?.rgb.count, 1)
        XCTAssertEqual(alone.fixtures.first?.cob.count, 0)
        XCTAssertEqual(alone.fixtures.first?.group, RopeRig.group)
        XCTAssertEqual(alone.fixtures.first?.address, 35)

        let both = snapshot(of: RopeRig.laserAndRopePatch())
        XCTAssertFalse(both.isDemo)
        XCTAssertTrue(both.freeLayout)
        XCTAssertEqual(both.fixtures.map(\.label), ["Laser", "Rope"])
        XCTAssertEqual(both.fixtures.map(\.appearance?.kind), [.laser, .strip])
        XCTAssertEqual(both.fixtures.map(\.group), [LaserRig.group, RopeRig.group])
        XCTAssertEqual(both.fixtures.map(\.address), [1, 35])
        XCTAssertEqual(both.fixtures.map(\.channels.count), [34, 0], "only a laser carries its raw bytes to the stage")
        XCTAssertEqual(both.fixtures.map(\.status), [.off, .off])
    }

    func testThePatchesSurviveSavingAndLoading() throws {
        for patch in [RopeRig.ropeOnlyPatch(), RopeRig.laserAndRopePatch()] {
            let decoded = try JSONDecoder().decode(Patch.self, from: JSONEncoder().encode(patch))
            XCTAssertEqual(decoded, patch)
        }
    }

    // MARK: The preset rows

    func testThePresetRowsSayHowToSetTheUnits() {
        XCTAssertTrue(RopeRig.ropeOnlyTitle.contains("A035"), RopeRig.ropeOnlyTitle)
        XCTAssertTrue(RopeRig.laserAndRopeTitle.contains("A001"), RopeRig.laserAndRopeTitle)
        XCTAssertTrue(RopeRig.laserAndRopeTitle.contains("A035"), RopeRig.laserAndRopeTitle)
        XCTAssertNotEqual(RopeRig.ropeOnlyTitle, RopeRig.laserAndRopeTitle)
        XCTAssertNotEqual(RopeRig.laserAndRopeTitle, LaserRig.laserOnlyTitle)

        for lines in [RopeRig.ropeOnlyInstructions, RopeRig.laserAndRopeInstructions] {
            XCTAssertTrue(lines.contains { $0.contains("35") && $0.contains("A035") }, "the decoder's address as its display shows it")
            XCTAssertTrue(lines.contains { $0.contains("Bluetooth") && $0.contains("Setup › DMX output") }, "the way without a decoder")
            XCTAssertEqual(Set(lines).count, lines.count, "the row lists its lines by their text")
            XCTAssertTrue(lines.allSatisfy { !$0.isEmpty })
        }
        XCTAssertFalse(RopeRig.ropeOnlyInstructions.contains { $0.contains("A001") }, "nothing about the laser")

        // The laser's two lines about the unit itself, word for word, before the rope's.
        let laser = Array(LaserRig.laserOnlyInstructions.prefix(2))
        XCTAssertTrue(laser[0].contains("34") && laser[1].contains("A001"))
        XCTAssertEqual(Array(RopeRig.laserAndRopeInstructions.prefix(2)), laser)
        XCTAssertFalse(
            RopeRig.laserAndRopeInstructions.contains(LaserRig.laserOnlyInstructions[2]), "the stage does not show only the laser here")
    }
}
