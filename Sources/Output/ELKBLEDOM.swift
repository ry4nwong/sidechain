import Foundation

/// Frames of the "ELK-BLEDOM" family of Bluetooth LED controllers (phone apps: duoCo Strip,
/// Lotus Lantern), plain dialect.
///
/// Every frame is nine bytes between `0x7e` and `0xef`, written without response to `writeUUID`.
/// Only colour, brightness and power exist here: the controller's own effects, strobe and
/// microphone modes are never sent.
public enum ELKBLEDOM {
    public static let serviceUUID = "FFF0"
    public static let writeUUID = "FFF3"
    public static let notifyUUID = "FFF4"

    /// A static colour. Black is dark.
    public static func color(_ c: RGB8) -> [UInt8] {
        [0x7e, 0x00, 0x05, 0x03, c.r, c.g, c.b, 0x00, 0xef]
    }

    /// The controller's own master level, clamped to 0…100.
    public static func brightness(percent: Int) -> [UInt8] {
        [0x7e, 0x00, 0x01, UInt8(min(max(percent, 0), 100)), 0x00, 0x00, 0x00, 0x00, 0xef]
    }

    public static func power(on: Bool) -> [UInt8] {
        on
            ? [0x7e, 0x00, 0x04, 0xf0, 0x00, 0x01, 0xff, 0x00, 0xef]
            : [0x7e, 0x00, 0x04, 0x00, 0x00, 0x00, 0xff, 0x00, 0xef]
    }

    /// A name the scan list offers: starts with "ELK-", "ELK~", "MELK" or "LEDBLE", any case.
    public static func isController(name: String?) -> Bool {
        guard let name else { return false }
        let upper = name.uppercased()
        return namePrefixes.contains { upper.hasPrefix($0) }
    }

    private static let namePrefixes = ["ELK-", "ELK~", "MELK", "LEDBLE"]
}
