import Foundation

/// The LED rope: one RGB light in a group of its own. The same patch entry is driven through a DMX
/// decoder on the wire and mirrored to the rope's Bluetooth controller.
///
/// Two ready-made rigs patch it: "Rope only", and "Laser + rope" next to the L2600 of `LaserRig`. Both
/// carry the room they were made for: the rope run up one side of the wall behind the booth, across the
/// top and down the other side, an arch as large as the stage allows, and the laser inside the top left
/// corner of that arch, throwing its light out of it towards the upper right.
///
/// The Stage panel no longer draws that room: it draws the tidy stage (`StageLayout.tidy`), where the
/// rope is a line along the floor and the laser stands in the middle. The drawing values below stay in
/// the patch and in `StageLayout.init(size:specs:)`, which still lays a room out.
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

    /// Where the laser of "Laser + rope" is drawn, from its group's place in the middle of the stage:
    /// inside the arch, tucked into its top left corner. Only the drawing moves (`PatchedFixture.offset`);
    /// the group stays where scenes find it.
    ///
    /// The offset takes the laser behind the back of the stage, which `StageLayout` draws as hung on the
    /// back wall, in slots (the room a light has in the row; an arch is 0.91 of one wide and high, its
    /// rope 0.02 thick, and the laser's housing at `laserScale` is 0.18 wide and 0.1 high):
    /// - x: 0.27 slots left of the middle. The inside of the arch's left leg is 0.435 slots to the left
    ///   and the housing reaches 0.36, so 0.075 slots of wall stay free between the two. The laser's
    ///   label, centred under the housing, then clears the leg on the smallest stage the app shows
    ///   (420 × 160 points, a slot of 126: the label ends 4 points from the rope).
    /// - y: the group's 0.5 and this make −0.615: the housing stands 0.615 slots above the floor line of
    ///   the back of the stage, which is itself about 0.1 slots above the arch's (8 % of the stage
    ///   height). Its top is then 0.815 slots up, 0.075 under the inside of the arch's top: the same gap
    ///   as at the side, which also keeps its corner 0.065 slots clear of the curve of the arch's corner.
    public static let laserOffset = StagePoint(x: -0.27, y: -1.115)
    /// Degrees the laser's beams are turned clockwise from "towards the viewer" (`RigGroup.rotation`):
    /// towards the upper right of the picture. At 55° the fan of the laser's default size (32° to either
    /// side) reaches from well above the housing down to just short of level: its middle crosses the top
    /// of the arch right of the housing, its lowest rays pass under the top and leave through the arch's
    /// upper right corner, and all of it runs on out of the picture at the top and the right. The widest
    /// figures (58° to either side) also come down across the arch's right leg.
    public static let laserAim = 55.0
    /// The laser's drawn size next to the rope: 0.45 of its size alone, a small box in the corner of a
    /// wall-high arch, just under a fifth as wide as the arch (`RigGroup.scale`). On the smallest stage
    /// the app shows it is still 23 by 12.5 points, enough for the housing and its aperture.
    public static let laserScale = 0.45

    /// Where the laser of "Laser + rope" was drawn before it moved inside the arch, and its size then.
    static let earlierLaserOffset = StagePoint(x: -0.46, y: -1.19)
    static let earlierLaserScale = 0.5

    /// A saved patch that still draws its laser where the earlier "Laser + rope" preset put it (beside a
    /// smaller arch), with the laser drawn as the preset draws it today; nil for every other patch.
    ///
    /// Only the two drawing values change, and only when both are exactly the earlier preset's and the
    /// rope's arch is in the patch as the preset draws it: a laser or a rope the user placed or sized
    /// differently is left alone. Addresses,
    /// groups, roles and the confirmation are untouched (the drawing is not part of what is confirmed).
    public static func redrawn(_ patch: Patch) -> Patch? {
        // The arch itself must be where and as large as the preset draws it: a rope the user moved,
        // turned or sized has its corner somewhere else.
        guard var layout = patch.layout,
            layout.groups.contains(where: {
                $0.id == group && $0.shape == .arch && $0.position == centre && $0.scale == 1 && $0.rotation == 0
            })
        else { return nil }
        var fixtures = patch.fixtures
        var changed = false
        for index in fixtures.indices where fixtures[index].offset == earlierLaserOffset {
            guard
                let g = layout.groups.firstIndex(where: { $0.id == fixtures[index].group }),
                layout.groups[g].shape == .laser, layout.groups[g].scale == earlierLaserScale, layout.groups[g].rotation == laserAim
            else { continue }
            fixtures[index].offset = laserOffset
            layout.groups[g].scale = laserScale
            changed = true
        }
        guard changed else { return nil }
        var out = patch
        out.fixtures = fixtures
        out.layout = layout
        return out
    }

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
