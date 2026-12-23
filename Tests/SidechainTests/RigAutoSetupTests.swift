import XCTest
@testable import SidechainCore

final class RigAutoSetupTests: XCTestCase {
    func testKnownBenchUpgradesWithoutMovingTheTestedLamp() throws {
        let bench = VarytecRig.tri180Test(), library = ProfileLibrary()
        let rig = try XCTUnwrap(RigAutoSetup.preparedRig(replacing: bench, library: library))
        XCTAssertEqual(rig.fixtures[0].id, bench.fixtures[0].id)
        XCTAssertEqual(rig.fixtures.map(\.address), [8, 24, 16])
        XCTAssertTrue(rig.isConfirmed(library: library))
        XCTAssertTrue(rig.validate(library: library).isEmpty)
    }
    /// The fresh install's rig is the laser (`StartingDefaultsTests`); the Varytec rig is prepared
    /// only for the bench patch.
    func testOnlyTheBenchPatchIsUpgradedAndCustomPatchKept() {
        let library = ProfileLibrary()
        XCTAssertEqual(RigAutoSetup.preparedRig(replacing: VarytecRig.tri180Test(), library: library)?.fixtures.count, 3)
        XCTAssertNil(RigAutoSetup.preparedRig(replacing: .empty, library: library), "an empty patch is never filled in")
        XCTAssertNil(RigAutoSetup.preparedRig(replacing: LaserRig.laserOnlyPatch(), library: library))
        var custom = VarytecRig.tri180Test()
        custom.fixtures[0].address = 50
        XCTAssertNil(RigAutoSetup.preparedRig(replacing: custom, library: library))
        XCTAssertNil(RigAutoSetup.preparedRig(replacing: VarytecRig.referenceRig(), library: library))
    }
}
