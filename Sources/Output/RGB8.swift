import Foundation

/// One colour as three bytes, for a light that is driven outside the DMX wire (a Bluetooth controller).
public struct RGB8: Equatable, Hashable, Sendable {
    public var r: UInt8
    public var g: UInt8
    public var b: UInt8

    public init(r: UInt8, g: UInt8, b: UInt8) {
        self.r = r
        self.g = g
        self.b = b
    }

    /// From levels 0…1, rounded to the nearest byte. Values outside the range are clamped; a
    /// non-finite level is 0.
    public init(red: Double, green: Double, blue: Double) {
        func byte(_ v: Double) -> UInt8 {
            guard v.isFinite else { return 0 }
            return UInt8((min(max(v, 0), 1) * 255).rounded())
        }
        self.init(r: byte(red), g: byte(green), b: byte(blue))
    }

    public static let black = RGB8(r: 0, g: 0, b: 0)
}
