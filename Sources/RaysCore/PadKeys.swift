import Foundation

/// The number keys of the keyboard and the numbers on the pad cards. They follow the pads a bank
/// shows (`SceneBankInfo.pads`), in on-screen order: House has keys 1–6, the EDM bank keys 1–4.
/// Stream Deck pads keep naming slots, which the session resolves with `SceneBankInfo.pad(for:)`.
extension SceneBankInfo {
    /// The pad the number key `number` plays: key 1 is the first pad shown. nil for a key without a pad.
    public func pad(key number: Int) -> SceneID? {
        let shown = pads
        guard number >= 1, number <= shown.count else { return nil }
        return shown[number - 1]
    }

    /// The key of the pad that plays for `slot`: the place on screen of the slot itself, or of the
    /// pad that stands in for it.
    public func key(for slot: SceneID) -> Int {
        (pads.firstIndex(of: pad(for: slot)) ?? 0) + 1
    }

    /// "1–6" for House, "1–4" for the EDM bank: the keys that play this bank's pads.
    public var keyRange: String { "1–\(pads.count)" }
}
