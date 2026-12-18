import Foundation
import RaysCore

// Elgato Stream Deck MK.2, driven directly over USB HID (no Elgato software).
//
// Elgato does not publish the protocol. What is written here was checked on 2026-12-17 against
// two open-source implementations (both MIT):
//   - python-elgato-streamdeck, src/StreamDeck/Devices/StreamDeckOriginalV2.py, which
//     DeviceManager.py uses for product 0x0080;
//   - node-elgato-stream-deck, packages/core/src: modelInfo.ts (product 0x0080 = "Stream Deck
//     MK.2" with `fifteenKeyProperties`), models/definitions.ts (5 × 3 keys of 72 pixels, left to
//     right, key data 3 bytes after the report ID), models/generic-gen2.ts (JPEG flipped on both
//     axes), services/imageWriter/headerGenerator.ts (Gen2), services/properties/gen2.ts.
// Nothing was copied from them; only the byte layout is the same.
//
// And against a real MK.2 (model 20GBA9901, firmware 1.00.001) on the same day. It declares
// reports of 512 (input), 1024 (output) and 32 (feature) bytes; feature reports 0x05 and 0x06
// returned the firmware and the serial number in exactly this layout; it accepted the
// brightness report and the image reports; a normal, shared open was enough. Not seen on the
// device that day: a key report with a key down (nobody pressed one during the check) and the
// picture on the keys (nobody looked). Those two rest on the libraries above.
//
// This file is the pure part: packets, key reports, the fixed layout and what each key shows.
// The device itself is opened by `StreamDeckService` in the app.

/// Constants and packet framing of the Stream Deck MK.2.
public enum StreamDeckMK2 {
    public static let vendorID = 0x0FD9
    public static let productID = 0x0080

    public static let columns = 5
    public static let rows = 3
    public static let keyCount = columns * rows
    /// Each key is a 72 × 72 pixel JPEG.
    public static let keyPixels = 72
    /// The device shows an image rotated by half a turn, so images are sent flipped on both axes.
    public static let flipsImageHorizontally = true
    public static let flipsImageVertically = true

    /// Output report that carries one page of a key image, report ID included.
    public static let imageReportLength = 1024
    public static let imageHeaderLength = 8
    public static let imagePayloadLength = imageReportLength - imageHeaderLength
    /// Feature reports (brightness, reset, firmware, serial), report ID included.
    public static let featureReportLength = 32
    /// Input report with the key states, report ID included.
    public static let inputReportLength = 512

    public static let keyReportID: UInt8 = 0x01
    public static let imageReportID: UInt8 = 0x02
    public static let commandReportID: UInt8 = 0x03
    public static let firmwareReportID: UInt8 = 0x05
    public static let serialReportID: UInt8 = 0x06
    /// Key states follow four header bytes (the report ID 01 and three more) in the input
    /// report, one byte per key, 512 bytes in all.
    public static let keyStateOffset = 4

    // MARK: Output

    /// The output reports that show `jpeg` on a key, in the order they must be written. Each is
    /// `02 07 key last lenLo lenHi pageLo pageHi`, then up to 1016 image bytes, zero padded to
    /// 1024. `len` is the number of image bytes in that report. Empty for an empty image or a
    /// key the deck does not have.
    public static func imageReports(key: Int, jpeg: [UInt8]) -> [[UInt8]] {
        guard (0..<keyCount).contains(key), !jpeg.isEmpty else { return [] }
        var reports: [[UInt8]] = []
        reports.reserveCapacity((jpeg.count + imagePayloadLength - 1) / imagePayloadLength)
        var sent = 0
        var page = 0
        while sent < jpeg.count {
            let length = min(jpeg.count - sent, imagePayloadLength)
            let isLast = sent + length == jpeg.count
            var report = [UInt8](repeating: 0, count: imageReportLength)
            report[0] = imageReportID
            report[1] = 0x07
            report[2] = UInt8(key)
            report[3] = isLast ? 1 : 0
            report[4] = UInt8(length & 0xFF)
            report[5] = UInt8((length >> 8) & 0xFF)
            report[6] = UInt8(page & 0xFF)
            report[7] = UInt8((page >> 8) & 0xFF)
            report.replaceSubrange(imageHeaderLength..<(imageHeaderLength + length), with: jpeg[sent..<(sent + length)])
            reports.append(report)
            sent += length
            page += 1
        }
        return reports
    }

    /// Feature report `03 08 percent`: brightness of the whole panel, 0…100.
    public static func brightnessReport(percent: Int) -> [UInt8] {
        var report = [UInt8](repeating: 0, count: featureReportLength)
        report[0] = commandReportID
        report[1] = 0x08
        report[2] = UInt8(min(max(percent, 0), 100))
        return report
    }

    /// Feature report `03 02`: the deck shows its own logo again, as when it is plugged in.
    public static let resetReport: [UInt8] = {
        var report = [UInt8](repeating: 0, count: featureReportLength)
        report[0] = commandReportID
        report[1] = 0x02
        return report
    }()

    // MARK: Input

    /// Serial number from feature report 0x06: `06 length` then ASCII.
    public static func serialNumber(featureReport: [UInt8]) -> String? {
        text(in: featureReport, reportID: serialReportID, from: 2)
    }

    /// Firmware version from feature report 0x05: `05 length`, four checksum bytes, then ASCII.
    public static func firmwareVersion(featureReport: [UInt8]) -> String? {
        text(in: featureReport, reportID: firmwareReportID, from: 6)
    }

    /// Printable ASCII from `start` up to the first zero or the length the report declares.
    private static func text(in report: [UInt8], reportID: UInt8, from start: Int) -> String? {
        guard report.count > start, report[0] == reportID else { return nil }
        let declared = Int(report[1]) + 2
        let end = declared > start ? min(declared, report.count) : report.count
        var scalars = String.UnicodeScalarView()
        for byte in report[start..<end] {
            if byte == 0 { break }
            if (0x20...0x7E).contains(byte) { scalars.append(Unicode.Scalar(byte)) }
        }
        let text = String(scalars).trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : text
    }

    /// Which keys are down, by key index, from input report 0x01. Nil for any other report.
    public static func keyStates(inputReport: [UInt8]) -> [Bool]? {
        guard inputReport.count >= keyStateOffset + keyCount, inputReport[0] == keyReportID else { return nil }
        return inputReport[keyStateOffset..<(keyStateOffset + keyCount)].map { $0 != 0 }
    }

    // MARK: Key positions

    /// Key indices run left to right, top to bottom: 0 is the top-left key, 14 the bottom-right.
    public static func keyIndex(row: Int, column: Int) -> Int? {
        guard (0..<rows).contains(row), (0..<columns).contains(column) else { return nil }
        return row * columns + column
    }

    public static func position(key: Int) -> (row: Int, column: Int)? {
        guard (0..<keyCount).contains(key) else { return nil }
        return (key / columns, key % columns)
    }
}

/// One key going down or up.
public struct StreamDeckKeyEdge: Equatable, Sendable {
    public var key: Int
    public var pressed: Bool

    public init(key: Int, pressed: Bool) {
        self.key = key; self.pressed = pressed
    }
}

/// Turns the key reports (the whole state, sent on every change) into press and release edges.
public struct StreamDeckKeyTracker: Sendable {
    public private(set) var held = [Bool](repeating: false, count: StreamDeckMK2.keyCount)

    public init() {}

    /// Edges in key order. A report that is not a key report changes nothing.
    public mutating func update(inputReport: [UInt8]) -> [StreamDeckKeyEdge] {
        guard let states = StreamDeckMK2.keyStates(inputReport: inputReport) else { return [] }
        var edges: [StreamDeckKeyEdge] = []
        for (key, down) in states.enumerated() where down != held[key] {
            held[key] = down
            edges.append(StreamDeckKeyEdge(key: key, pressed: down))
        }
        return edges
    }

    /// Forgets every held key (the deck was unplugged) and returns their releases.
    public mutating func releaseAll() -> [StreamDeckKeyEdge] {
        var edges: [StreamDeckKeyEdge] = []
        for key in held.indices where held[key] {
            held[key] = false
            edges.append(StreamDeckKeyEdge(key: key, pressed: false))
        }
        return edges
    }
}

// MARK: - Layout

/// What a key is for.
public enum StreamDeckRole: Hashable, Sendable {
    /// Scene pad of the selected bank, 0…5.
    case pad(Int)
    case bank, auto, flash, buildDrop, firstBeat, playPause, lights, stop, blackout
}

/// What a key press or release asks the show to do.
public enum StreamDeckAction: Equatable, Sendable {
    /// Scene pad of the selected bank, 0…5.
    case pad(Int)
    case nextBank
    case toggleAuto
    /// Held = Flash on.
    case flash(Bool)
    /// Held = Build, released = Drop.
    case buildDrop(Bool)
    case firstBeat
    case playPause
    case toggleLights
    case stop
    case toggleBlackout

    /// Behind an open scene editor nothing may replace the preview being edited: the same rule
    /// as for MIDI controllers (`ShowSession.perform`), plus Play, which starts a scene. Auto may
    /// be switched: the session starts no pad for it while the editor is open.
    public var blockedWhileEditing: Bool {
        switch self {
        case .pad, .nextBank, .firstBeat, .playPause, .buildDrop(true): return true
        case .toggleAuto, .flash, .buildDrop(false), .toggleLights, .stop, .toggleBlackout: return false
        }
    }
}

/// The layout the app starts with (the user's own is `StreamDeckKeys`):
///
///     Pad 1       Pad 2       Pad 3    Pad 4    Pad 5
///     Pad 6       Bank        Auto     Flash    Build → Drop
///     First beat  Play/Pause  Lights   Stop     Blackout
public enum StreamDeckLayout {
    /// Role of each key, by key index.
    public static let roles: [StreamDeckRole] = [
        .pad(0), .pad(1), .pad(2), .pad(3), .pad(4),
        .pad(5), .bank, .auto, .flash, .buildDrop,
        .firstBeat, .playPause, .lights, .stop, .blackout,
    ]

    public static func role(key: Int) -> StreamDeckRole? {
        roles.indices.contains(key) ? roles[key] : nil
    }

    public static func key(for role: StreamDeckRole) -> Int? { roles.firstIndex(of: role) }

    /// What an edge does in this layout (`StreamDeckKeys.action`).
    public static func action(for edge: StreamDeckKeyEdge) -> StreamDeckAction? {
        StreamDeckKeys.standard.action(for: edge, held: [])
    }

    /// What ends when the deck goes away with these keys down (`StreamDeckKeys.actionsWhenLost`).
    public static func actionsWhenLost(held: [Bool]) -> [StreamDeckAction] {
        StreamDeckKeys.standard.actionsWhenLost(held: held)
    }
}

// MARK: - The user's keys

/// What each key of the deck does, as the user arranged it in Setup: any function on any key, a key
/// left empty, or one function on several keys. Saved in the preferences as fifteen names.
public struct StreamDeckKeys: Codable, Equatable, Sendable {
    /// The role of each key by key index; nil is an empty key. Always `StreamDeckMK2.keyCount` long.
    public private(set) var roles: [StreamDeckRole?]

    /// The layout the app starts with (`StreamDeckLayout`).
    public static let standard = StreamDeckKeys(StreamDeckLayout.roles)

    public init() { self = .standard }

    /// A list that is too short leaves the missing keys empty; one that is too long loses its end.
    public init(_ roles: [StreamDeckRole?]) {
        let count = StreamDeckMK2.keyCount
        self.roles = Array(roles.prefix(count)) + [StreamDeckRole?](repeating: nil, count: max(0, count - roles.count))
    }

    public func role(key: Int) -> StreamDeckRole? {
        roles.indices.contains(key) ? roles[key] : nil
    }

    /// Puts `role` on a key (nil empties it). A key the deck does not have changes nothing.
    public mutating func set(_ role: StreamDeckRole?, key: Int) {
        guard roles.indices.contains(key) else { return }
        roles[key] = role
    }

    /// Every key that has `role`, in key order.
    public func keys(for role: StreamDeckRole) -> [Int] { roles.indices.filter { roles[$0] == role } }

    /// Keys act when pressed. Only Flash and Build → Drop also act when released, and with one of
    /// them on several keys they act as one: on with the first key down, off with the last one up.
    /// `held`: the keys that are down after this edge.
    public func action(for edge: StreamDeckKeyEdge, held: [Bool]) -> StreamDeckAction? {
        guard let role = role(key: edge.key) else { return nil }
        switch role {
        case .flash, .buildDrop:
            let others = keys(for: role).contains { $0 != edge.key && held.indices.contains($0) && held[$0] }
            if others { return nil }
            return role == .flash ? .flash(edge.pressed) : .buildDrop(edge.pressed)
        default: break
        }
        guard edge.pressed else { return nil }
        switch role {
        case let .pad(index): return .pad(index)
        case .bank: return .nextBank
        case .auto: return .toggleAuto
        case .firstBeat: return .firstBeat
        case .playPause: return .playPause
        case .lights: return .toggleLights
        case .stop: return .stop
        case .blackout: return .toggleBlackout
        case .flash, .buildDrop: return nil
        }
    }

    /// The deck went away with these keys down. Flash is released. A held Build is stopped: its
    /// release never arrives, and it must not become a Drop nobody asked for.
    public func actionsWhenLost(held: [Bool]) -> [StreamDeckAction] {
        func down(_ role: StreamDeckRole) -> Bool { keys(for: role).contains { held.indices.contains($0) && held[$0] } }
        var actions: [StreamDeckAction] = []
        if down(.flash) { actions.append(.flash(false)) }
        if down(.buildDrop) { actions.append(.stop) }
        return actions
    }

    /// The layout changes to `next` with these keys down. A held Flash or Build → Drop whose key
    /// gets another role would never see its release: it ends here, by the rules of `actionsWhenLost`.
    public func actionsWhenChanged(to next: StreamDeckKeys, held: [Bool]) -> [StreamDeckAction] {
        func ends(_ role: StreamDeckRole) -> Bool {
            let down = { (keys: StreamDeckKeys) in keys.keys(for: role).contains { held.indices.contains($0) && held[$0] } }
            return down(self) && !down(next)
        }
        var actions: [StreamDeckAction] = []
        if ends(.flash) { actions.append(.flash(false)) }
        if ends(.buildDrop) { actions.append(.stop) }
        return actions
    }

    // MARK: Saved form

    /// Fifteen names in key order; an empty key is an empty name. A name this build does not know
    /// reads as an empty key, and a value that is not a list reads as the standard layout.
    public init(from decoder: Decoder) throws {
        guard let names = try? decoder.singleValueContainer().decode([String].self) else {
            self = .standard
            return
        }
        self.init(names.map { StreamDeckRole(savedName: $0) })
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(roles.map { $0?.savedName ?? "" })
    }
}

extension StreamDeckRole {
    /// Every role a key can have, in the order Setup lists them.
    public static let all: [StreamDeckRole] =
        (0..<6).map { .pad($0) } + [.bank, .auto, .flash, .buildDrop, .firstBeat, .playPause, .lights, .stop, .blackout]

    /// The name a role is saved under: "pad1"…"pad6", "bank", "auto", "flash", "buildDrop",
    /// "firstBeat", "playPause", "lights", "stop", "blackout".
    public var savedName: String {
        switch self {
        case let .pad(index): return "pad\(index + 1)"
        case .bank: return "bank"
        case .auto: return "auto"
        case .flash: return "flash"
        case .buildDrop: return "buildDrop"
        case .firstBeat: return "firstBeat"
        case .playPause: return "playPause"
        case .lights: return "lights"
        case .stop: return "stop"
        case .blackout: return "blackout"
        }
    }

    public init?(savedName: String) {
        guard let role = Self.all.first(where: { $0.savedName == savedName }) else { return nil }
        self = role
    }
}

// MARK: - What the keys show

/// A colour on a key, components 0…1.
public struct StreamDeckColor: Equatable, Sendable {
    public var r: Double
    public var g: Double
    public var b: Double

    public init(_ r: Double, _ g: Double, _ b: Double) {
        self.r = Self.limited(r); self.g = Self.limited(g); self.b = Self.limited(b)
    }

    /// A scene colour as the preview shows it (the white channel folded in).
    public init(_ color: LightColor) {
        let p = color.previewRGB
        self.init(p.r, p.g, p.b)
    }

    private static func limited(_ v: Double) -> Double { v.isFinite ? min(max(v, 0), 1) : 0 }

    public func scaled(_ k: Double) -> StreamDeckColor { StreamDeckColor(r * k, g * k, b * k) }

    /// Perceived brightness, 0…1.
    public var luminance: Double {
        let red = 0.2126 * r
        let green = 0.7152 * g
        let blue = 0.0722 * b
        return red + green + blue
    }
}

/// How one key looks. The app draws it into the key's 72 × 72 image.
public struct StreamDeckKeyFace: Equatable, Sendable {
    public enum Border: Equatable, Sendable {
        case none
        case solid
        /// Alternates between shown and hidden, about twice a second.
        case pulsing
    }

    /// A small mark in the corner of the key.
    public enum Mark: Equatable, Sendable { case locked, searching }

    public var title: String
    public var subtitle: String?
    /// One colour fills the key; several make a gradient from the top-left to the bottom-right
    /// corner, like the scene buttons on screen.
    public var background: [StreamDeckColor]
    public var text: StreamDeckColor
    public var border: Border
    /// Drawn darker: the key is off, or it is a pad that is not playing.
    public var dim: Bool
    public var mark: Mark?

    public init(
        title: String, subtitle: String? = nil, background: [StreamDeckColor], text: StreamDeckColor = StreamDeckKeyFace.light,
        border: Border = .none, dim: Bool = false, mark: Mark? = nil
    ) {
        self.title = title; self.subtitle = subtitle
        self.background = background.isEmpty ? [StreamDeckKeyFace.neutral] : background
        self.text = text; self.border = border; self.dim = dim; self.mark = mark
    }

    /// Key colours, close to the app's own (`Theme`) but stronger: the keys are small and far away.
    public static let neutral = StreamDeckColor(0.17, 0.17, 0.20)
    public static let dark = StreamDeckColor(0.04, 0.04, 0.05)
    public static let light = StreamDeckColor(0.97, 0.94, 0.88)
    public static let black = StreamDeckColor(0, 0, 0)
    public static let green = StreamDeckColor(0.20, 0.80, 0.42)
    public static let red = StreamDeckColor(0.92, 0.20, 0.16)
    public static let amber = StreamDeckColor(0.98, 0.72, 0.26)
    public static let lavender = StreamDeckColor(0.74, 0.68, 0.96)
    public static let white = StreamDeckColor(1, 1, 1)
}

/// The show, as far as the deck displays it. Built by the app whenever one of these changes.
public struct StreamDeckShowState: Equatable, Sendable {
    /// One scene pad of the selected bank.
    public struct Pad: Equatable, Sendable {
        public var title: String
        public var colors: [StreamDeckColor]

        public init(title: String, colors: [StreamDeckColor]) {
            self.title = title; self.colors = colors
        }
    }

    /// The beat tracker's state while "Listen" is the beat source.
    public enum Listen: Equatable, Sendable { case locked, searching }

    /// Auto (the music picks the scene), as the Auto key shows it.
    public enum Auto: Equatable, Sendable {
        case off
        /// On, but the beat source is not Listen: there is no music to follow.
        case needsListen
        /// On with Listen, but no sound yet.
        case waiting
        /// On and following the music; the word for the part it reads ("Breakdown", "Build", "Drop").
        case following(String)
    }

    /// The six pads of the selected bank.
    public var pads: [Pad] = []
    /// The pad of the selected bank whose scene plays; nil for a scene from elsewhere.
    public var playingPad: Int?
    /// The pad of the selected bank that waits for its beat.
    public var queuedPad: Int?
    public var stopped = true
    public var auto = Auto.off
    public var autoOn: Bool { auto != .off }
    public var blackout = false
    /// The user asked for output (it may still be waiting for the DMX interface).
    public var lightsOn = false
    public var flashing = false
    /// Build is held (the Build scene plays).
    public var building = false
    public var bankName = ""
    /// See `tempoText(bpm:)`.
    public var tempoText = ""
    /// Nil unless "Listen" is the beat source.
    public var listen: Listen?

    public init() {}

    /// The tempo in tenths of a BPM, the precision the key shows. Nil without a tempo.
    public static func tempoTenths(bpm: Double?) -> Int? {
        guard let bpm, bpm.isFinite, bpm > 0, bpm < 10_000 else { return nil }
        return Int((bpm * 10).rounded())
    }

    /// "140.0", or a dash without a tempo. The text depends only on `tempoTenths(bpm:)`, so the
    /// key is redrawn exactly when that number changes.
    public static func tempoText(bpm: Double?) -> String {
        guard let tenths = tempoTenths(bpm: bpm) else { return "—" }
        return "\(tenths / 10).\(tenths % 10)"
    }
}

/// The face of every key for a show state, and which keys to redraw.
public enum StreamDeckFaces {
    /// Faces by key index, for the keys as the user arranged them. An empty key is dark.
    public static func faces(for state: StreamDeckShowState, keys: StreamDeckKeys = .standard) -> [StreamDeckKeyFace] {
        keys.roles.map { role in role.map { face(for: $0, state: state) } ?? empty }
    }

    /// A key with no function: nothing on it.
    public static let empty = StreamDeckKeyFace(title: "", background: [StreamDeckKeyFace.black], dim: true)

    /// Keys whose face differs. Everything when there is nothing to compare with.
    public static func changedKeys(from old: [StreamDeckKeyFace]?, to new: [StreamDeckKeyFace]) -> [Int] {
        guard let old, old.count == new.count else { return Array(new.indices) }
        return new.indices.filter { old[$0] != new[$0] }
    }

    /// A pulsing border is on some key, so the deck needs the blink timer.
    public static func needsPulse(_ faces: [StreamDeckKeyFace]) -> Bool { faces.contains { $0.border == .pulsing } }

    public static func face(for role: StreamDeckRole, state s: StreamDeckShowState) -> StreamDeckKeyFace {
        typealias Face = StreamDeckKeyFace
        switch role {
        case let .pad(index): return padFace(index, s)
        case .bank:
            return Face(
                title: s.bankName.isEmpty ? String(localized: "BANK") : s.bankName, subtitle: String(localized: "BANK"),
                background: [Face.neutral], text: Face.lavender)
        case .auto: return autoFace(s.auto)
        case .flash:
            return s.flashing
                ? Face(title: String(localized: "FLASH"), background: [Face.white], text: Face.black, border: .solid)
                : Face(
                    title: String(localized: "FLASH"), subtitle: String(localized: "HOLD"), background: [Face.neutral], text: Face.amber,
                    dim: true)
        case .buildDrop:
            return s.building
                ? Face(
                    title: String(localized: "BUILD"), subtitle: String(localized: "→ DROP"), background: [Face.amber], text: Face.black,
                    border: .solid)
                : Face(
                    title: String(localized: "BUILD"), subtitle: String(localized: "→ DROP"), background: [Face.neutral], text: Face.amber,
                    dim: true)
        case .firstBeat:
            let mark = s.listen.map { $0 == .locked ? Face.Mark.locked : Face.Mark.searching }
            return Face(
                title: s.tempoText.isEmpty ? "—" : s.tempoText, subtitle: String(localized: "1ST BEAT"), background: [Face.neutral],
                mark: mark)
        case .playPause:
            return s.stopped
                ? Face(title: String(localized: "PLAY"), background: [Face.lavender], text: Face.black)
                : Face(title: String(localized: "PAUSE"), background: [Face.neutral], text: Face.lavender)
        case .lights:
            return s.lightsOn
                ? Face(title: String(localized: "LIGHTS"), subtitle: "ON", background: [Face.green], text: Face.black)
                : Face(title: String(localized: "LIGHTS"), subtitle: "OFF", background: [Face.neutral], dim: true)
        case .stop:
            return Face(title: "STOP", background: [Face.neutral], dim: s.stopped)
        case .blackout:
            return s.blackout
                ? Face(title: "BLACKOUT", subtitle: "ON", background: [Face.red], text: Face.white, border: .solid)
                : Face(title: "BLACKOUT", background: [Face.dark], text: Face.red)
        }
    }

    /// Green with the level while Auto follows the music, amber lettering while it is on with
    /// nothing to follow, grey while off.
    private static func autoFace(_ auto: StreamDeckShowState.Auto) -> StreamDeckKeyFace {
        typealias Face = StreamDeckKeyFace
        switch auto {
        case .off:
            return Face(title: "AUTO", subtitle: "OFF", background: [Face.neutral], dim: true)
        case .needsListen:
            return Face(title: "AUTO", subtitle: String(localized: "NO LISTEN"), background: [Face.neutral], text: Face.amber)
        case .waiting:
            return Face(title: "AUTO", subtitle: String(localized: "WAITING"), background: [Face.neutral], text: Face.amber)
        case let .following(level):
            let word = level.trimmingCharacters(in: .whitespaces).uppercased()
            return Face(
                title: "AUTO", subtitle: word.isEmpty ? "ON" : word, background: [Face.green], text: Face.black, border: .solid)
        }
    }

    /// A pad shows its scene's name on the scene's own colours: lit with a border while it plays,
    /// with a pulsing border while it waits for its beat, dim otherwise.
    private static func padFace(_ index: Int, _ s: StreamDeckShowState) -> StreamDeckKeyFace {
        let pad = s.pads.indices.contains(index) ? s.pads[index] : nil
        let name = pad?.title.trimmingCharacters(in: .whitespaces) ?? ""
        let playing = !s.stopped && s.playingPad == index
        let queued = s.queuedPad == index
        var face = StreamDeckKeyFace(
            title: name.isEmpty ? String(index + 1) : name, background: pad?.colors ?? [], text: StreamDeckKeyFace.white)
        if queued {
            face.border = .pulsing
        } else if playing {
            face.border = .solid
        }
        face.dim = !playing && !queued
        return face
    }
}
