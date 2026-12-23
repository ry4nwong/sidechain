import Foundation
import SidechainCore

/// The light mirrored over Bluetooth, as saved in preferences.
public struct BluetoothLightSettings: Codable, Equatable, Sendable {
    /// Off until the user turns it on (turning it on is what asks for Bluetooth permission).
    public var enabled = false
    /// CoreBluetooth identifier of the chosen controller on this Mac (a UUID string). Identifiers
    /// differ per Mac, and names are not unique, so the name is only for display.
    public var deviceID: String?
    public var deviceName: String?
    /// The patched fixture to mirror; nil picks one automatically (see `mirroredFixture`).
    public var fixtureID: UUID?

    public init() {}

    enum CodingKeys: String, CodingKey { case enabled, deviceID, deviceName, fixtureID }

    /// Tolerant: any missing or malformed field falls back to its default, the others are still read.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? false
        deviceID = (try? c.decodeIfPresent(String.self, forKey: .deviceID)) ?? nil
        deviceName = (try? c.decodeIfPresent(String.self, forKey: .deviceName)) ?? nil
        fixtureID = (try? c.decodeIfPresent(UUID.self, forKey: .fixtureID)) ?? nil
    }

    /// The fixture to mirror: `fixtureID` when it is still in the patch and its profile has an RGB
    /// channel (`rgbSegmentCount > 0`); otherwise the first fixture in the group `RopeRig.group`
    /// with an RGB channel; otherwise nil.
    public func mirroredFixture(in patch: Patch, library: ProfileLibrary) -> UUID? {
        let profiles = patch.library(base: library)
        func hasRGB(_ fixture: PatchedFixture) -> Bool {
            (profiles.profile(id: fixture.profileID)?.rgbSegmentCount ?? 0) > 0
        }
        if let id = fixtureID, let saved = patch.fixtures.first(where: { $0.id == id }), hasRGB(saved) { return id }
        let groups = patch.groupIDs(library: library)
        for (fixture, group) in zip(patch.fixtures, groups) where group == RopeRig.group && hasRGB(fixture) {
            return fixture.id
        }
        return nil
    }

    /// The patched lights that could be mirrored: those with an RGB channel, in patch order.
    public static func mirrorChoices(in patch: Patch, library: ProfileLibrary) -> [PatchedFixture] {
        let profiles = patch.library(base: library)
        return patch.fixtures.filter { (profiles.profile(id: $0.profileID)?.rgbSegmentCount ?? 0) > 0 }
    }

    /// Whether Setup has a choice to offer: more than one light could be mirrored, or one could and
    /// none is (a light outside the rope's group is never picked automatically). With a rope as the
    /// only light of its kind there is nothing to choose, and Setup only names it.
    public func offersMirrorChoice(in patch: Patch, library: ProfileLibrary) -> Bool {
        let choices = Self.mirrorChoices(in: patch, library: library)
        return choices.count > 1 || (!choices.isEmpty && mirroredFixture(in: patch, library: library) == nil)
    }
}
