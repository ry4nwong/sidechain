import Foundation
import SidechainCore

/// What the Scenes panel shows: the pads of a bank, or the scenes the user made ("My scenes").
///
/// My scenes is a tab beside the banks, not a bank: it has as many pads as there are own scenes, and
/// the selected bank stays what it was underneath (the Stream Deck and Auto keep following it).
public enum SceneTab: Equatable, Sendable {
    case bank(SceneBank)
    case mine

    /// The number keys that play own scenes while their tab shows: 1 to 9, in the order of the list.
    public static let mineKeys = 9

    /// The tab on screen. My scenes is there only while the user has a scene of their own: with none
    /// (never made, or the last one deleted) the selected bank shows.
    public static func shown(mineSelected: Bool, bank: SceneBank, personalCount: Int) -> SceneTab {
        mineSelected && personalCount > 0 ? .mine : .bank(bank)
    }

    /// The place in the list of the own scene that key `number` plays; nil for a key without a scene.
    public static func personalIndex(forKey number: Int, count: Int) -> Int? {
        (1...mineKeys).contains(number) && number <= count ? number - 1 : nil
    }

    /// The key of the own scene at `index` of the list; nil from the tenth scene on.
    public static func key(forPersonalIndex index: Int) -> Int? {
        (0..<mineKeys).contains(index) ? index + 1 : nil
    }
}
