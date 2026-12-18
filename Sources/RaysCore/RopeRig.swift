import Foundation

/// The LED rope: one RGB light in a group of its own. The same patch entry is driven through a DMX
/// decoder on the wire and mirrored to the rope's Bluetooth controller.
///
/// Two ready-made rigs patch it: "Rope only", and "Laser + rope" next to the L2600 of `LaserRig`.
public enum RopeRig {
    /// The bundled profile the rope is patched with (`Profiles/community.generic.strip-rgb-3ch.json`).
    public static let profileID = "community.generic.strip-rgb-3ch"
    /// The rope's own group.
    public static let group = RigGroupID("rope")
    /// The rope's DMX address in every ready-made rig: right after the laser's 34 channels, so a
    /// decoder set to A035 works with or without the laser.
    public static let address = 35

    public static let ropeOnlyTitle = String(localized: "Rope only · RGB · A035")
    /// What to set on the rope's decoder, the way without one, and what the preset does on screen.
    public static let ropeOnlyInstructions = connectionInstructions + [String(localized: "The stage then shows only the rope.")]

    public static let laserAndRopeTitle = String(localized: "Laser + rope · A001 + A035")
    /// The laser's two lines about the unit itself, as "Laser only" gives them, then the rope's.
    public static let laserAndRopeInstructions = Array(LaserRig.laserOnlyInstructions.prefix(2)) + connectionInstructions

    /// The two ways the rope gets its light: a DMX decoder at `address`, or the Bluetooth mirror.
    private static let connectionInstructions = [
        String(localized: "On the rope: set its DMX decoder to address 35 (the display shows A035)."),
        String(
            localized: "No decoder? Turn on the Bluetooth light in Setup › DMX output instead: the rope follows this light over Bluetooth."),
    ]

    /// Where the rope stands when it is the only light: the middle of the stage, like the laser alone.
    private static let centre = StagePoint(x: 0.5, y: 0.5)

    /// Where the rope stands next to the laser of `LaserRig`: the same place across the stage, further
    /// to the front, which the preview draws lower.
    ///
    /// - x stays the laser's. Scenes rank, chase and split groups by x (`SpatialRig`), so a rope at
    ///   another x would turn the laser into the "left half" of the rig and change how scenes reach it.
    ///   At one x both are simply the centre, and the laser behaves exactly as in "Laser only".
    /// - y only moves the drawing. `StageLayout` lowers a light by 16% of the stage height from back to
    ///   front, and a strip is at most 4.13% of that height thick (0.95 × 0.055 of a slot of 0.79), so
    ///   0.26 in front of the laser puts the top of the rope on the line the laser's housing stands on:
    ///   a line right under the housing, below the beams. Further forward the rope would cover the
    ///   laser's label, which is drawn 23 points under that line.
    private static let inFrontOfLaser = StagePoint(x: 0.5, y: 0.76)

    /// The rope alone: one RGB light at address 35 in its own centred group, drawn as a strip. The layout
    /// is not the classic one, so no stand-in triangles appear next to it. Returned unconfirmed, like the
    /// other presets.
    public static func ropeOnlyPatch(universe: Int = 1) -> Patch {
        Patch(fixtures: [rope(universe: universe)], layout: RigLayout(groups: [ropeGroup(at: centre)]))
    }

    /// The L2600 at address 1 in its group and the rope at address 35 in its own. The laser and its group
    /// are the ones `LaserRig.laserOnlyPatch` builds; the rope stands in front of it. Returned unconfirmed.
    public static func laserAndRopePatch(universe: Int = 1) -> Patch {
        var patch = LaserRig.laserOnlyPatch(universe: universe)
        patch.fixtures.append(rope(universe: universe))
        let laserGroups = patch.layout?.groups ?? []
        patch.layout = RigLayout(groups: laserGroups + [ropeGroup(at: inFrontOfLaser)])
        return patch
    }

    private static func rope(universe: Int) -> PatchedFixture {
        PatchedFixture(label: "Rope", profileID: profileID, universe: universe, address: address, group: group)
    }

    /// The rope's group. It carries the centre role: scenes that light the centre light the rope, the
    /// busiest light of the built-in scenes.
    private static func ropeGroup(at position: StagePoint) -> RigGroup {
        RigGroup(
            id: group, name: String(localized: "Rope"), labelColor: SceneRGB(r: 1, g: 0.5, b: 0.85), shape: .strip,
            position: position, roles: [TrackTarget.centerRole])
    }
}
