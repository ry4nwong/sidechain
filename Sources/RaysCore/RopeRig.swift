import Foundation

/// The LED rope: one RGB light in a group of its own. The same patch entry is driven through a DMX
/// decoder on the wire and mirrored to the rope's Bluetooth controller.
///
/// Two ready-made rigs patch it: "Rope only", and "Laser + rope" next to the L2600 of `LaserRig`. Both
/// show the room they are made for: the rope run up one side of the wall behind the booth, across the
/// top and down the other side, and the laser to the left of the top left corner of that arch, throwing
/// its light across the wall towards the upper right.
public enum RopeRig {
    /// The bundled profile the rope is patched with (`Profiles/community.generic.rope-arch-rgb-3ch.json`):
    /// three colour channels, drawn as an arch. A straight rope takes `community.generic.strip-rgb-3ch`.
    public static let profileID = "community.generic.rope-arch-rgb-3ch"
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

    /// Where the rope's group stands in both rigs: the middle of the stage, like the laser's.
    ///
    /// Next to the laser, x has to be the laser's. Scenes rank, chase and split groups by x (`SpatialRig`),
    /// so a rope at another x would turn the laser into the "left half" of the rig and change how scenes
    /// reach it. At one x both are simply the centre, and the laser behaves exactly as in "Laser only".
    private static let centre = StagePoint(x: 0.5, y: 0.5)

    // MARK: Where the laser is drawn next to the rope

    /// Where the laser of "Laser + rope" is drawn, from its group's place in the middle of the stage: to
    /// the left of the arch's top left corner. Only the drawing moves (`PatchedFixture.offset`); the group
    /// stays where scenes find it.
    ///
    /// The offset takes the laser behind the back of the stage, which `StageLayout` draws as hung on the
    /// back wall, in slots (the room a light has in the row; an arch is 0.58 of one wide and 0.744 high):
    /// - x: 0.46 slots left of the middle. The arch reaches 0.29 slots to the left and the laser's housing
    ///   at `laserScale` is 0.2 slots wide, so 0.07 slots stay free between the two, and the laser's
    ///   label under the housing clears the arch's leg.
    /// - y: the group's 0.5 and this make −0.69: the housing stands 0.69 slots above the floor line of
    ///   the back of the stage, which is itself about 0.1 slots above the arch's (8 % of the stage
    ///   height). That is just above the top of the arch, so level light passes over it.
    public static let laserOffset = StagePoint(x: -0.46, y: -1.19)
    /// Degrees the laser's beams are turned clockwise from "towards the viewer" (`RigGroup.rotation`):
    /// towards the upper right of the picture. At 55° the fan of the laser's default size (32° to either
    /// side) reaches from well above the arch down to just short of level, so it runs over the top of the
    /// arch and out of the picture at the top and the right. The widest figures (58° to either side) also
    /// come down across the arch's upper right corner.
    public static let laserAim = 55.0
    /// The laser's drawn size next to the rope: half its size alone, a small box beside a wall-high arch
    /// (`RigGroup.scale`).
    public static let laserScale = 0.5

    /// The rope alone: one RGB light at address 35 in its own centred group, drawn as an arch. The layout
    /// is not the classic one, so no stand-in triangles appear next to it. Returned unconfirmed, like the
    /// other presets.
    public static func ropeOnlyPatch(universe: Int = 1) -> Patch {
        Patch(fixtures: [rope(universe: universe)], layout: RigLayout(groups: [ropeGroup]))
    }

    /// The L2600 at address 1 in its group and the rope at address 35 in its own. The laser and its group
    /// are the ones `LaserRig.laserOnlyPatch` builds, at the same place for the scenes; only how the laser
    /// is drawn differs (`laserOffset`, `laserAim`, `laserScale`). The rope is the arch of "Rope only".
    /// Returned unconfirmed.
    public static func laserAndRopePatch(universe: Int = 1) -> Patch {
        var patch = LaserRig.laserOnlyPatch(universe: universe)
        for index in patch.fixtures.indices { patch.fixtures[index].offset = laserOffset }
        var laserGroups = patch.layout?.groups ?? []
        for index in laserGroups.indices {
            laserGroups[index].rotation = laserAim
            laserGroups[index].scale = laserScale
        }
        patch.fixtures.append(rope(universe: universe))
        patch.layout = RigLayout(groups: laserGroups + [ropeGroup])
        return patch
    }

    private static func rope(universe: Int) -> PatchedFixture {
        PatchedFixture(label: "Rope", profileID: profileID, universe: universe, address: address, group: group)
    }

    /// The rope's group. It carries the centre role: scenes that light the centre light the rope, the
    /// busiest light of the built-in scenes.
    private static var ropeGroup: RigGroup {
        RigGroup(
            id: group, name: String(localized: "Rope"), labelColor: SceneRGB(r: 1, g: 0.5, b: 0.85), shape: .arch,
            position: centre, roles: [TrackTarget.centerRole])
    }
}
