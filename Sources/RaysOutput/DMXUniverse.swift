import Foundation

/// Sizes of a DMX512 universe.
public enum DMX {
    /// Channels in one universe.
    public static let slots = 512
}

/// The number of a DMX universe in the patch, zero-based (0…32767). The Open DMX cable carries one
/// universe; the number only says which fixtures of the patch belong to it.
public struct PortAddress: Hashable, Comparable, Codable, Sendable, CustomStringConvertible {
    public let rawValue: UInt16

    public init?(_ value: Int) {
        guard (0...0x7FFF).contains(value) else { return nil }
        rawValue = UInt16(value)
    }

    public var description: String { String(rawValue) }
    public static func < (lhs: PortAddress, rhs: PortAddress) -> Bool { lhs.rawValue < rhs.rawValue }
}
