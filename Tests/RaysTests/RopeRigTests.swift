import CoreGraphics
import XCTest
@testable import RaysOutput
@testable import RaysTempo
@testable import RaysCore
@testable import RaysEngine

/// The rope's ready-made rigs: "Rope only" and "Laser + rope". One RGB light at address 35 in a group of
/// its own, alone or next to the L2600 of `LaserRig`, drawn as the arch it makes on the wall behind the
/// booth, with the laser to the left of its top left corner.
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

    /// The stage as the preview lays it out for a patch: every light drawn from its profile at its
    /// position, with the drawing hints of its group.
    private func stage(_ patch: Patch, size: CGSize) throws -> StageLayout {
        let rig = PatchRig(patch: patch, library: library)
        let specs = try patch.fixtures.indices.map { index -> StageFixtureSpec in
            let group = rig.layout.groups[rig.fixtureGroups[index]]
            var spec = StageFixtureSpec(profile: try XCTUnwrap(library.profile(id: patch.fixtures[index].profileID)))
            spec.position = rig.fixturePositions[index]
            spec.rotation = group.rotation
            spec.scale = group.scale
            return spec
        }
        return StageLayout(size: size, specs: specs)
    }

    /// One frame of the engine with `patch` loaded, as the stage receives it.
    private func snapshot(of patch: Patch) -> EngineSnapshot {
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

    private func bounds(_ points: [CGPoint]) -> CGRect {
        let xs = points.map(\.x), ys = points.map(\.y)
        return CGRect(x: xs.min() ?? 0, y: ys.min() ?? 0, width: (xs.max() ?? 0) - (xs.min() ?? 0), height: (ys.max() ?? 0) - (ys.min() ?? 0))
    }

    func testTheConstantsOtherPartsRelyOnKeepTheirValues() {
        XCTAssertEqual(RopeRig.profileID, "community.generic.rope-arch-rgb-3ch")
        XCTAssertEqual(RopeRig.group, RigGroupID("rope"))
        XCTAssertEqual(RopeRig.address, 35)
    }

    // MARK: The profile

    func testTheRopeProfileIsThreeColourChannelsDrawnAsAnArch() throws {
        let profile = try XCTUnwrap(library.profile(id: RopeRig.profileID))
        XCTAssertEqual(profile.channels.map(\.kind), [.red, .green, .blue])
        XCTAssertEqual(profile.footprint, 3)
        XCTAssertEqual(profile.rgbSegmentCount, 1)
        XCTAssertEqual(profile.cobCount, 0)
        XCTAssertFalse(profile.hasControls)
        XCTAssertNil(profile.laser)
        XCTAssertTrue(profile.isGeneric)
        XCTAssertFalse(profile.isVerified, "not tested on a decoder yet")
        XCTAssertEqual(profile.appearance.kind, .arch)
        XCTAssertEqual(profile.appearance, FixtureAppearance(kind: .arch))
        XCTAssertEqual(profile.problems, [])
    }

    /// The straight strip the rope was patched with before stays in the library, with the same channels:
    /// only the drawing differs, and neither is part of the other's fingerprint.
    func testTheStraightStripProfileIsStillThereWithTheSameChannels() throws {
        let strip = try XCTUnwrap(library.profile(id: "community.generic.strip-rgb-3ch"))
        let arch = try XCTUnwrap(library.profile(id: RopeRig.profileID))
        XCTAssertEqual(strip.appearance, FixtureAppearance(kind: .strip))
        XCTAssertEqual(strip.channels, arch.channels)
        XCTAssertEqual(strip.footprint, arch.footprint)
        XCTAssertNotEqual(strip.name, arch.name, "the two are told apart in the list of profiles")
    }

    /// Alone, the rope is a tall arch in the middle of the stage, on the floor line, in one colour.
    func testTheRopeAloneIsDrawnAsATallArchInTheMiddle() throws {
        for size in stageSizes {
            let layout = try stage(RopeRig.ropeOnlyPatch(), size: size)
            let rope = try XCTUnwrap(layout.fixtures.first)
            XCTAssertEqual(rope.kind, .arch)
            let box = bounds(rope.outline)
            XCTAssertEqual(box.midX, size.width / 2, accuracy: 0.5, "centred at \(size)")
            XCTAssertEqual(box.maxY, layout.floor, accuracy: 0.001, "on the floor line at \(size)")
            XCTAssertGreaterThan(box.height, size.height * 0.5, "tall at \(size)")
            XCTAssertGreaterThan(box.height, box.width * 1.2, "clearly taller than wide at \(size)")
            XCTAssertLessThan(box.height, box.width * 1.4)
            XCTAssertGreaterThan(box.minY, 0)
            XCTAssertLessThanOrEqual(rope.labelCenter.y + 7, size.height, "its label fits at \(size)")
            XCTAssertEqual(Set(rope.facets.map(\.segment)), [0], "one colour along the whole rope")
            XCTAssertTrue(rope.facets.allSatisfy { $0.cob == nil })
            XCTAssertEqual(layout.fixtureIndex(at: rope.tube[0]), 0)
            XCTAssertEqual(layout.fixtureIndex(at: rope.labelCenter), 0)
        }
    }

    // MARK: Rope only

    func testRopeOnlyIsOneRGBLightAtAddress35InItsOwnCentredGroup() throws {
        let patch = RopeRig.ropeOnlyPatch()
        XCTAssertEqual(patch.fixtures.count, 1)
        let rope = try XCTUnwrap(patch.fixtures.first)
        XCTAssertEqual(rope.label, "Rope")
        XCTAssertEqual(rope.profileID, "community.generic.rope-arch-rgb-3ch")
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
        XCTAssertEqual(group.shape, .arch)
        XCTAssertEqual(group.rotation, 0)
        XCTAssertEqual(group.scale, 1)
        XCTAssertEqual(group.position, StagePoint(x: 0.5, y: 0.5))
        XCTAssertTrue(group.roles.contains("center"), "it follows the centre light of the built-in scenes")
        XCTAssertEqual(group.master, 1)
        XCTAssertNil(patch.confirmedFingerprint, "the user still confirms it on the real rope")
        XCTAssertTrue(patch.customProfiles.isEmpty)
    }

    // MARK: Laser + rope

    func testLaserAndRopeIsTheLaserOnlyRigPlusTheRope() throws {
        let patch = RopeRig.laserAndRopePatch()
        XCTAssertEqual(patch.fixtures.map(\.label), ["Laser", "Rope"])
        XCTAssertEqual(patch.fixtures.map(\.profileID), ["ehaho.l2600-34ch", "community.generic.rope-arch-rgb-3ch"])
        XCTAssertEqual(patch.fixtures.map(\.address), [1, 35])
        XCTAssertEqual(patch.fixtures.map(\.group), [RigGroupID("laser"), RigGroupID("rope")])
        XCTAssertEqual(patch.fixtures.map(\.universe), [1, 1])
        XCTAssertTrue(patch.fixtures.allSatisfy { $0.role == nil })
        XCTAssertEqual(Set(patch.fixtures.map(\.id)).count, 2)

        let layout = try XCTUnwrap(patch.layout)
        XCTAssertFalse(layout.isClassic)
        XCTAssertEqual(layout.groups.map(\.id), [LaserRig.group, RopeRig.group])
        // The laser's group is the one of “Laser only”, at the same place for the scenes. Only its two
        // drawing hints differ.
        let laserOnly = try XCTUnwrap(LaserRig.laserOnlyPatch().layout?.groups.first)
        XCTAssertEqual(layout.groups[0].position, laserOnly.position, "the laser's group has not moved")
        XCTAssertEqual(layout.groups[0].position, StagePoint(x: 0.5, y: 0.5))
        var withoutHints = layout.groups[0]
        withoutHints.rotation = laserOnly.rotation
        withoutHints.scale = laserOnly.scale
        XCTAssertEqual(withoutHints, laserOnly, "everything but the drawing hints is “Laser only”")

        let rope = layout.groups[1]
        XCTAssertEqual(rope.name, "Rope")
        XCTAssertEqual(rope.shape, .arch)
        XCTAssertTrue(rope.roles.contains("center"))
        XCTAssertEqual(rope.position, laserOnly.position, "the same place on the stage as the laser's group")
        XCTAssertEqual(rope, try XCTUnwrap(RopeRig.ropeOnlyPatch().layout?.groups.first), "the rope's group is the one of “Rope only”")
        XCTAssertNotEqual(rope.labelColor, laserOnly.labelColor, "the two groups are told apart by colour")
        XCTAssertNil(patch.confirmedFingerprint, "the user still confirms it on the real units")
        XCTAssertTrue(patch.customProfiles.isEmpty)
    }

    /// Where the laser is drawn comes from drawing data only: its own offset inside its group and the
    /// group's two drawing hints.
    func testTheLaserIsMovedAndAimedByDrawingDataOnly() throws {
        let patch = RopeRig.laserAndRopePatch()
        XCTAssertEqual(patch.fixtures.map(\.offset), [RopeRig.laserOffset, nil])
        let laser = try XCTUnwrap(patch.layout?.groups.first)
        XCTAssertEqual(laser.rotation, RopeRig.laserAim)
        XCTAssertEqual(laser.scale, RopeRig.laserScale)

        // To the left and behind the back of the stage, which the stage draws as up the back wall.
        XCTAssertLessThan(RopeRig.laserOffset.x, 0)
        XCTAssertLessThan(laser.position.y + RopeRig.laserOffset.y, 0)
        // Clockwise from “towards the viewer”, short of level: towards the upper right.
        XCTAssertGreaterThan(RopeRig.laserAim, 0)
        XCTAssertLessThan(RopeRig.laserAim, 90)
        XCTAssertLessThan(RopeRig.laserScale, 1, "a small box beside the arch")
        XCTAssertGreaterThan(RopeRig.laserScale, 0.25)

        // None of it reaches the wire: the same bytes as with the laser where “Laser only” puts it.
        var plain = patch
        plain.fixtures[0].offset = nil
        plain.layout?.groups[0].rotation = 0
        plain.layout?.groups[0].scale = 1
        XCTAssertEqual(patch.fingerprint(library: library), plain.fingerprint(library: library))
        XCTAssertEqual(PatchRig(patch: patch, library: library).spatial, PatchRig(patch: plain, library: library).spatial)
        XCTAssertEqual(LaserRig.laserOnlyPatch().fixtures[0].offset, nil, "“Laser only” is as it was")
        XCTAssertEqual(LaserRig.laserOnlyPatch().layout?.groups[0].rotation, 0)
        XCTAssertEqual(LaserRig.laserOnlyPatch().layout?.groups[0].scale, 1)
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
        let centre = StagePoint(x: 0.5, y: 0.5)
        XCTAssertEqual(
            rig.fixturePositions, [StagePoint(x: centre.x + RopeRig.laserOffset.x, y: centre.y + RopeRig.laserOffset.y), centre],
            "the laser is drawn off its group's place, the rope on its own")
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

    /// On the stage the rope is the arch of “Rope only”, and the laser's housing hangs to the left of the
    /// arch's top left corner, at about the height of its top: beside it, never on it, inside the picture.
    func testTheLaserHangsLeftOfTheArchsTopLeftCorner() throws {
        for size in stageSizes + [CGSize(width: 900, height: 600), CGSize(width: 420, height: 160)] {
            let layout = try stage(RopeRig.laserAndRopePatch(), size: size)
            XCTAssertEqual(layout.fixtures.map(\.kind), [.laser, .arch])
            let laser = layout.fixtures[0], rope = layout.fixtures[1]
            XCTAssertEqual(rope, try stage(RopeRig.ropeOnlyPatch(), size: size).fixtures[0], "the same arch as alone at \(size)")

            let housing = bounds(laser.outline), arch = bounds(rope.outline)
            // Beside the arch: a gap, smaller than the housing is wide.
            XCTAssertLessThan(housing.maxX, arch.minX, "left of the arch at \(size)")
            XCTAssertLessThan(arch.minX - housing.maxX, housing.width, "and close to it at \(size)")
            XCTAssertGreaterThan(arch.minX - housing.maxX, 2, "\(size)")
            // At about the height of the arch's top: the housing ends just above it, so its light passes over.
            XCTAssertLessThanOrEqual(housing.maxY, arch.minY, "not below the top of the arch at \(size)")
            XCTAssertLessThan(arch.minY - housing.maxY, housing.height, "and right above it at \(size)")
            XCTAssertLessThan(arch.minY - laser.center.y, arch.height * 0.2, "\(size)")
            // A small box beside a wall-high arch, inside the picture.
            XCTAssertLessThan(housing.width, arch.width * 0.5, "\(size)")
            XCTAssertGreaterThanOrEqual(housing.minX, 0, "\(size)")
            XCTAssertGreaterThan(housing.minY, 0, "\(size)")
            let alone = try stage(LaserRig.laserOnlyPatch(), size: size).fixtures[0]
            XCTAssertEqual(laser.width, alone.width * RopeRig.laserScale, accuracy: 0.001)
            XCTAssertEqual(laser.height, alone.height * RopeRig.laserScale, accuracy: 0.001)

            // Both labels are readable: the laser's under its housing and beside the arch's leg, the
            // rope's under the floor line.
            XCTAssertGreaterThan(laser.labelCenter.y, housing.maxY)
            XCTAssertLessThan(laser.labelCenter.x + 17, arch.minX, "the laser's label clears the arch at \(size)")
            XCTAssertLessThan(laser.labelCenter.y + 7, layout.floor, "\(size)")
            XCTAssertGreaterThan(rope.labelCenter.y - 7, arch.maxY, "the rope's label is under the arch at \(size)")
            XCTAssertLessThanOrEqual(rope.labelCenter.y + 7, size.height, "the rope's label fits at \(size)")
            XCTAssertEqual(rope.labelCenter.x, size.width / 2, accuracy: 0.5)

            XCTAssertEqual(layout.fixtureIndex(at: laser.center), 0)
            XCTAssertEqual(layout.fixtureIndex(at: laser.labelCenter), 0)
            XCTAssertEqual(layout.fixtureIndex(at: rope.tube[0]), 1)
            XCTAssertEqual(layout.fixtureIndex(at: rope.tube[rope.tube.count / 2]), 1)
            XCTAssertEqual(layout.fixtureIndex(at: rope.labelCenter), 1)
        }
    }

    /// The laser's light leaves from there towards the upper right, over the arch, and may cross the
    /// whole stage on its way out of the picture.
    func testTheLasersBeamsFanOverTheArchTowardsTheUpperRight() throws {
        for size in stageSizes {
            let layout = try stage(RopeRig.laserAndRopePatch(), size: size)
            let slot = try XCTUnwrap(layout.laserSlot(at: 0))
            XCTAssertEqual(slot.rect, CGRect(origin: .zero, size: size), "not clipped to the band above the housing at \(size)")
            XCTAssertEqual(slot.aperture, layout.fixtures[0].center)
            XCTAssertEqual(slot.aim, RopeRig.laserAim * .pi / 180, accuracy: 1e-12)

            let arch = bounds(layout.fixtures[1].outline)
            XCTAssertLessThan(slot.aperture.x, arch.minX)
            XCTAssertLessThan(slot.aperture.y, arch.minY, "level light passes over the arch at \(size)")

            // A layer as the laser's defaults throw it: its middle goes up and to the right, and so does
            // every one of its rays; none of them comes down on the arch.
            let state = LaserLayerState(
                on: true, group: 0, pattern: 0, color: nil, size: 64.0 / 127, sizeSpeed: 0, angle: 0, spin: 0, x: 0, y: 0, driftX: 0,
                driftY: 0)
            let beam = LaserBeam(slot, LaserPlacement(state: state, motion: LaserMotion(), layer: 0))
            XCTAssertEqual(try XCTUnwrap(beam.angle(of: .zero)), slot.aim, accuracy: 1e-12)
            for i in 0..<36 {
                let q = CGPoint(x: cos(Double(i) / 36 * 2 * .pi), y: sin(Double(i) / 36 * 2 * .pi))
                let angle = try XCTUnwrap(beam.angle(of: q))
                XCTAssertGreaterThan(angle, 0, "to the right at \(size)")
                XCTAssertLessThan(angle, .pi / 2, "and upwards at \(size)")
                let end = beam.point(at: angle, distance: beam.reach)
                XCTAssertFalse(slot.rect.contains(end), "out of the picture at \(size)")
                XCTAssertTrue(end.x > size.width || end.y < 0, "at the right or the top at \(size)")
            }
        }
        // “Laser only” is not turned: its light still opens towards the viewer, above its housing.
        let alone = try stage(LaserRig.laserOnlyPatch(), size: stageSizes[0])
        let slot = try XCTUnwrap(alone.laserSlot(at: 0))
        XCTAssertEqual(slot.aim, 0)
        XCTAssertEqual(slot.rect.maxY, alone.fixtures[0].center.y)
    }

    /// The engine draws exactly the patched lights, the rope with its three bytes and its arch, and
    /// hands the stage where and how to draw the laser.
    func testTheEngineShowsTheLaserAndTheRope() {
        let alone = snapshot(of: RopeRig.ropeOnlyPatch())
        XCTAssertFalse(alone.isDemo)
        XCTAssertTrue(alone.freeLayout)
        XCTAssertEqual(alone.fixtures.count, 1)
        XCTAssertEqual(alone.fixtures.first?.status, .off)
        XCTAssertEqual(alone.fixtures.first?.appearance?.kind, .arch)
        XCTAssertEqual(alone.fixtures.first?.rgb.count, 1)
        XCTAssertEqual(alone.fixtures.first?.cob.count, 0)
        XCTAssertEqual(alone.fixtures.first?.group, RopeRig.group)
        XCTAssertEqual(alone.fixtures.first?.address, 35)
        XCTAssertEqual(alone.fixtures.first?.position, StagePoint(x: 0.5, y: 0.5))
        XCTAssertEqual(alone.fixtures.first?.rotation, 0)
        XCTAssertEqual(alone.fixtures.first?.scale, 1)

        let both = snapshot(of: RopeRig.laserAndRopePatch())
        XCTAssertFalse(both.isDemo)
        XCTAssertTrue(both.freeLayout)
        XCTAssertEqual(both.fixtures.map(\.label), ["Laser", "Rope"])
        XCTAssertEqual(both.fixtures.map(\.appearance?.kind), [.laser, .arch])
        XCTAssertEqual(both.fixtures.map(\.group), [LaserRig.group, RopeRig.group])
        XCTAssertEqual(both.fixtures.map(\.address), [1, 35])
        XCTAssertEqual(both.fixtures.map(\.channels.count), [34, 0], "only a laser carries its raw bytes to the stage")
        XCTAssertEqual(both.fixtures.map(\.status), [.off, .off])
        XCTAssertEqual(both.fixtures.map(\.rotation), [RopeRig.laserAim, 0], "the laser's aim reaches the stage")
        XCTAssertEqual(both.fixtures.map(\.scale), [RopeRig.laserScale, 1])
        XCTAssertEqual(
            both.fixtures.map(\.position),
            [StagePoint(x: 0.5 + RopeRig.laserOffset.x, y: 0.5 + RopeRig.laserOffset.y), StagePoint(x: 0.5, y: 0.5)])

        // “Laser only” reaches the stage as it always did.
        let laserOnly = snapshot(of: LaserRig.laserOnlyPatch())
        XCTAssertEqual(laserOnly.fixtures.map(\.rotation), [0])
        XCTAssertEqual(laserOnly.fixtures.map(\.scale), [1])
        XCTAssertEqual(laserOnly.fixtures.map(\.position), [StagePoint(x: 0.5, y: 0.5)])
    }

    /// Where the laser is drawn changes nothing on the wire: the laser's 34 bytes are the ones of
    /// “Laser only”, frame for frame.
    func testTheLaserSendsTheSameBytesWhereverItIsDrawn() {
        let both = snapshot(of: RopeRig.laserAndRopePatch())
        let laserOnly = snapshot(of: LaserRig.laserOnlyPatch())
        XCTAssertEqual(both.fixtures.first?.channels, laserOnly.fixtures.first?.channels)
        XCTAssertEqual(both.fixtures.first?.rgb, laserOnly.fixtures.first?.rgb)
    }

    /// The Bluetooth mirror finds the rope by its group and its colour channels, in both rigs.
    func testTheBluetoothMirrorStillFindsTheRope() {
        for patch in [RopeRig.ropeOnlyPatch(), RopeRig.laserAndRopePatch()] {
            let rope = patch.fixtures.first { $0.group == RopeRig.group }
            XCTAssertNotNil(rope)
            XCTAssertEqual(BluetoothLightSettings().mirroredFixture(in: patch, library: library), rope?.id)
        }
    }

    func testThePatchesSurviveSavingAndLoading() throws {
        for patch in [RopeRig.ropeOnlyPatch(), RopeRig.laserAndRopePatch()] {
            let decoded = try JSONDecoder().decode(Patch.self, from: JSONEncoder().encode(patch))
            XCTAssertEqual(decoded, patch)
        }
    }

    // MARK: Patches saved before the rope was an arch

    /// “Laser + rope” as the version before the arch saved it: the rope patched with the straight strip
    /// profile, in front of a laser without drawing hints of its own.
    private let savedWithTheStrip = #"""
        {
          "customProfiles" : [],
          "fixtures" : [
            {
              "address" : 1,
              "group" : "laser",
              "id" : "5A1C0A8E-4A53-4E0B-9C0D-0D7C1E6B2A11",
              "label" : "Laser",
              "profileID" : "ehaho.l2600-34ch",
              "universe" : 1
            },
            {
              "address" : 35,
              "group" : "rope",
              "id" : "C2B7F0D4-6E1A-4B7F-8F65-3B9E5D2A7C42",
              "label" : "Rope",
              "profileID" : "community.generic.strip-rgb-3ch",
              "universe" : 1
            }
          ],
          "layout" : {
            "groups" : [
              {
                "id" : "laser",
                "labelColor" : { "b" : 0.6, "g" : 1, "r" : 0.45 },
                "master" : 1,
                "name" : "Laser",
                "position" : { "x" : 0.5, "y" : 0.5 },
                "roles" : [ "center" ],
                "rotation" : 0,
                "scale" : 1,
                "shape" : "laser"
              },
              {
                "id" : "rope",
                "labelColor" : { "b" : 0.85, "g" : 0.5, "r" : 1 },
                "master" : 1,
                "name" : "Rope",
                "position" : { "x" : 0.5, "y" : 0.76 },
                "roles" : [ "center" ],
                "rotation" : 0,
                "scale" : 1,
                "shape" : "strip"
              }
            ]
          }
        }
        """#

    /// It still loads, validates, mirrors and is drawn as it was: a strip right under a laser that is
    /// not turned.
    func testAPatchSavedWithTheStripProfileStillLoadsAndIsDrawnAsAStrip() throws {
        let patch = try JSONDecoder().decode(Patch.self, from: Data(savedWithTheStrip.utf8))
        XCTAssertEqual(patch.fixtures.map(\.profileID), ["ehaho.l2600-34ch", "community.generic.strip-rgb-3ch"])
        XCTAssertEqual(patch.fixtures.map(\.address), [1, 35])
        XCTAssertEqual(patch.fixtures.map(\.offset), [nil, nil])
        XCTAssertEqual(patch.layout?.groups.map(\.shape), [.laser, .strip])
        XCTAssertEqual(patch.layout?.groups.map(\.rotation), [0, 0])
        XCTAssertEqual(patch.layout?.groups.map(\.scale), [1, 1])
        XCTAssertEqual(patch.validate(library: library), [])
        XCTAssertEqual(try JSONDecoder().decode(Patch.self, from: JSONEncoder().encode(patch)), patch)
        XCTAssertEqual(BluetoothLightSettings().mirroredFixture(in: patch, library: library), patch.fixtures[1].id)

        let visuals = snapshot(of: patch).fixtures
        XCTAssertEqual(visuals.map(\.appearance?.kind), [.laser, .strip])
        XCTAssertEqual(visuals.map(\.rotation), [0, 0])
        XCTAssertEqual(visuals.map(\.scale), [1, 1])

        for size in stageSizes {
            let layout = try stage(patch, size: size)
            XCTAssertEqual(layout.fixtures.map(\.kind), [.laser, .strip])
            let laser = layout.fixtures[0], rope = layout.fixtures[1]
            XCTAssertGreaterThan(rope.width, rope.height * 10, "long and thin at \(size)")
            XCTAssertGreaterThanOrEqual(rope.facets.count, 12, "a row of pixels at \(size)")
            let laserBottom = bounds(laser.outline).maxY, ropeTop = bounds(rope.outline).minY
            XCTAssertGreaterThanOrEqual(ropeTop, laserBottom, "the rope starts where the laser ends at \(size)")
            XCTAssertLessThan(ropeTop - laserBottom, 6, "and sits right under it at \(size)")
            XCTAssertEqual(rope.center.x, laser.center.x, accuracy: 0.5)
            // The laser is drawn exactly where “Laser only” draws it, its light above its housing.
            let alone = try stage(LaserRig.laserOnlyPatch(), size: size)
            XCTAssertEqual(laser, alone.fixtures[0])
            XCTAssertEqual(layout.laserSlot(at: 0), alone.laserSlot(at: 0))
            XCTAssertGreaterThan(ropeTop, try XCTUnwrap(layout.laserSlot(at: 0)).rect.maxY, "below the beams at \(size)")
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
