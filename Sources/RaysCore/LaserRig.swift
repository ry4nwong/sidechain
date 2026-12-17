import Foundation

/// The "Laser only" ready-made rig: one Ehaho L2600 in its 34-channel mode, alone on the stage, so the
/// preview shows just the laser and its looks can be explored before any other light is patched.
public enum LaserRig {
    /// The bundled profile the rig patches (`Profiles/ehaho.l2600-34ch.json`).
    public static let profileID = "ehaho.l2600-34ch"
    /// The laser's own group.
    public static let group = RigGroupID("laser")

    public static let laserOnlyTitle = String(localized: "Laser only · L2600 · 34CH · A001")
    /// What to set on the unit, and what the preset does on screen.
    public static let laserOnlyInstructions = [
        String(localized: "On the laser: choose the 34-channel DMX mode (the remote has a “DMX 34CH” button)."),
        String(localized: "Set the address to 1: the display shows A001."),
        String(localized: "The stage then shows only the laser. Add the Laser panel with Layout to choose and edit its looks."),
    ]

    /// One L2600 at address 1 in a centred group of its own, drawn as a laser. The layout is not the
    /// classic one, so no stand-in triangles appear next to it. The group carries the centre role:
    /// scenes that light the centre light the laser's group, which gives the laser its colour and tells
    /// a look that follows the scene when to switch on. Returned unconfirmed, like the other presets.
    public static func laserOnlyPatch(universe: Int = 1) -> Patch {
        let laser = RigGroup(
            id: group, name: String(localized: "Laser"), labelColor: SceneRGB(r: 0.45, g: 1, b: 0.6), shape: .laser,
            position: StagePoint(x: 0.5, y: 0.5), roles: [TrackTarget.centerRole])
        return Patch(
            fixtures: [PatchedFixture(label: "Laser", profileID: profileID, universe: universe, address: 1, group: group)],
            layout: RigLayout(groups: [laser]))
    }
}
