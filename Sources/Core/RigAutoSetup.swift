import Foundation

/// Rigs the app prepares by itself: the one a fresh install starts with, and the upgrade of the
/// original single-lamp bench patch. Any other saved patch is kept as it is.
public enum RigAutoSetup {
    /// The rig of a fresh install: the laser alone (`LaserRig.laserOnlyPatch()`), so the stage shows it
    /// at once. It is returned unconfirmed and must be saved that way: nothing is sent to a laser
    /// until its owner has ticked the confirmation in Setup › Lights for the real unit.
    /// nil when the library lacks the laser's profile (it ships in `Profiles/`).
    public static func startingRig(library: ProfileLibrary) -> Patch? {
        let rig = LaserRig.laserOnlyPatch()
        guard rig.validate(library: library).isEmpty else { return nil }
        return rig
    }

    /// The Varytec reference rig for a saved patch that is exactly the original bench test (one
    /// TRI 180, 08CH, A008, universe 1); nil for every other patch.
    public static func preparedRig(replacing bench: Patch, library: ProfileLibrary) -> Patch? {
        guard bench.customProfiles.isEmpty, bench.fixtures.count == 1,
            let fixture = bench.fixtures.first,
            fixture.profileID == "varytec.tri180.8", fixture.address == 8, fixture.universe == 1
        else { return nil }
        var rig = VarytecRig.referenceRig()
        rig.fixtures[0].id = fixture.id
        guard rig.validate(library: library).isEmpty else { return nil }
        // This is a named, preconfigured rig requested by its owner. Physical
        // addresses remain printed in Setup and cannot be programmed over DMX.
        rig.setConfirmed(true, library: library)
        return rig
    }
}
