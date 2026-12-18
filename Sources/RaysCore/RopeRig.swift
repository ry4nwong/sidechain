import Foundation

/// The LED rope: one RGB light in a group of its own. The same patch entry is driven through a DMX
/// decoder on the wire and mirrored to the rope's Bluetooth controller.
public enum RopeRig {
    /// The bundled profile the rope is patched with (`Profiles/community.generic.strip-rgb-3ch.json`).
    public static let profileID = "community.generic.strip-rgb-3ch"
    /// The rope's own group.
    public static let group = RigGroupID("rope")
    /// The rope's DMX address in every ready-made rig: right after the laser's 34 channels, so a
    /// decoder set to A035 works with or without the laser.
    public static let address = 35
}
