import Foundation

// What the laser bench needs to learn an unknown laser and to say a look in words: the user's own
// names for what the values of a channel show on the real unit, a way to walk through the values one
// step at a time, and sentences for a channel's setting. Pure; nothing here runs on the 30 Hz path.

// MARK: - Names

/// The names the user gave to what a laser's channels show: "from 32 on, this channel draws a star".
///
/// A name belongs to a band of values: from the value it was given at up to the value before the next
/// name of the same channel (255 for the last). Values under the first name of a channel have none.
/// A manual says what a channel is for; only the unit in front of the user says what each value looks
/// like, and these names are where that is written down.
public struct LaserNames: Codable, Equatable, Sendable {
    public static let maxNameLength = 24

    /// One name, and the value its band starts at.
    public struct Entry: Codable, Equatable, Sendable {
        public var value: UInt8
        public var name: String

        public init(value: UInt8, name: String) {
            self.value = value
            self.name = name
        }
    }

    /// Channel (1-based) → its names, ascending by value, one per value, none empty.
    public private(set) var channels: [Int: [Entry]]

    public init() { channels = [:] }

    public var isEmpty: Bool { channels.isEmpty }

    /// The names of a channel, ascending by value; empty without any.
    public func entries(channel: Int) -> [Entry] { channels[channel] ?? [] }

    /// The entry whose band `value` falls in: the one with the highest value at or under it.
    public func entry(channel: Int, value: UInt8) -> Entry? {
        entries(channel: channel).last { $0.value <= value }
    }

    /// The name of the band `value` falls in; nil under the first name and for a channel without names.
    public func name(channel: Int, value: UInt8) -> String? { entry(channel: channel, value: value)?.name }

    /// The values the name at `value` covers; nil where no name reaches.
    public func band(channel: Int, value: UInt8) -> ClosedRange<UInt8>? {
        let list = entries(channel: channel)
        guard let index = list.lastIndex(where: { $0.value <= value }) else { return nil }
        let end = index + 1 < list.count ? list[index + 1].value - 1 : 255
        return list[index].value...end
    }

    /// Gives the band that starts at `value` the name `name`: a new band from there on, or another
    /// name for the band that already starts there. A name that is empty once it is cleaned removes
    /// the band that starts at `value` (the values go back to the name before it, if any).
    ///
    /// Two bands in a row with the same name are one band: naming a value what the values before it
    /// are already called adds nothing, so the same name given value after value stays one entry.
    public mutating func setName(_ name: String, channel: Int, value: UInt8) {
        guard channel >= 1 else { return }
        var list = entries(channel: channel)
        list.removeAll { $0.value == value }
        let clean = Self.cleanName(name)
        if !clean.isEmpty { list.append(Entry(value: value, name: clean)) }
        list.sort { $0.value < $1.value }
        var merged: [Entry] = []
        for entry in list where merged.last?.name != entry.name { merged.append(entry) }
        channels[channel] = merged.isEmpty ? nil : merged
    }

    /// Removes the name of the band `value` falls in, wherever in the band the value is.
    public mutating func removeName(channel: Int, value: UInt8) {
        guard let entry = entry(channel: channel, value: value) else { return }
        setName("", channel: channel, value: entry.value)
    }

    /// Trimmed single-line name, at most `maxNameLength` characters; "" when nothing is left.
    public static func cleanName(_ raw: String) -> String {
        let words = raw.split(whereSeparator: { $0.isWhitespace || $0.isNewline })
        return String(words.joined(separator: " ").prefix(maxNameLength)).trimmingCharacters(in: .whitespaces)
    }

    /// The same names with the rules of this type applied: clean names, none empty, one per value
    /// (the last one written wins), ascending, no channel under 1.
    public var sanitized: LaserNames {
        var out = LaserNames()
        for (channel, list) in channels where channel >= 1 {
            for entry in list { out.setName(entry.name, channel: channel, value: entry.value) }
        }
        return out
    }

    // MARK: Codable

    /// Saved as `{"4": [{"value": 0, "name": "Dolphin"}, …]}`: the channel number as the key.
    private struct ChannelKey: CodingKey {
        var stringValue: String
        var intValue: Int? { Int(stringValue) }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { stringValue = String(intValue) }
    }

    /// An entry that may fail to decode without failing its list.
    private struct Lossy: Decodable {
        var entry: Entry?
        init(from decoder: Decoder) throws { entry = try? Entry(from: decoder) }
    }

    /// Tolerant: a channel that is not a number, a list that is not a list and an entry that does not
    /// decode are skipped, the rest is read.
    public init(from decoder: Decoder) throws {
        var names = LaserNames()
        if let container = try? decoder.container(keyedBy: ChannelKey.self) {
            for key in container.allKeys {
                guard let channel = Int(key.stringValue), let list = try? container.decode([Lossy].self, forKey: key) else { continue }
                for entry in list.compactMap(\.entry) { names.setName(entry.name, channel: channel, value: entry.value) }
            }
        }
        self = names
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: ChannelKey.self)
        for channel in channels.keys.sorted() {
            try container.encode(entries(channel: channel), forKey: ChannelKey(stringValue: String(channel)))
        }
    }
}

// MARK: - Walking through the values

/// Moving through the 256 values of a channel one step at a time, so each one stays on the laser long
/// enough to be seen.
public enum LaserWalk {
    /// How far one step of the walk goes, as the bench offers it.
    public static let stepOptions = [1, 2, 4, 8, 16]
    /// Seconds each value stays while the bench walks by itself.
    public static let secondOptions: [Double] = [1, 2, 3, 5]

    /// `value` moved by `steps` (negative: back), kept inside 0…255. No wrap: the walk ends at an edge.
    public static func value(_ value: UInt8, movedBy steps: Int) -> UInt8 {
        UInt8(min(255, max(0, Int(value) + steps)))
    }

    /// The walk has nowhere left to go in the direction of `step`.
    public static func isAtEnd(_ value: UInt8, step: Int) -> Bool {
        step >= 0 ? value == 255 : value == 0
    }
}

// MARK: - A setting in words

extension LaserLayerMap {
    /// A layer's main controls by what they do, in the order the bench lists them.
    public enum Role: String, CaseIterable, Sendable {
        case power, group, pattern, color, zoom, rotation, moveX, moveY

        /// The plain name the bench gives the control: "Pattern", "Size", "Spin".
        public var title: String {
            switch self {
            case .power: return String(localized: "On / off")
            case .group: return String(localized: "Pattern set")
            case .pattern: return String(localized: "Pattern")
            case .color: return String(localized: "Colour")
            case .zoom: return String(localized: "Size")
            case .rotation: return String(localized: "Spin")
            case .moveX: return String(localized: "Move sideways")
            case .moveY: return String(localized: "Move up and down")
            }
        }
    }

    /// The channel (1-based) that plays `role` in this layer; nil when the layer has none.
    public func channel(_ role: Role) -> Int? {
        switch role {
        case .power: return power
        case .group: return group
        case .pattern: return pattern
        case .color: return color
        case .zoom: return zoom
        case .rotation: return rotation
        case .moveX: return moveX
        case .moveY: return moveY
        }
    }
}

extension FixtureProfile {
    /// The plain controls of layer `layer` (0-based) the bench shows first, with the channel each one
    /// is: everything in `Role` the layer has except on/off (the section's switch), in `Role` order.
    /// A channel listed twice is shown once, and one that is not a control is left out.
    public func laserSimpleControls(layer: Int) -> [(role: LaserLayerMap.Role, channel: Int)] {
        guard let map = laser, layer >= 0, layer < map.layers.count else { return [] }
        var seen = Set<Int>()
        return LaserLayerMap.Role.allCases.compactMap { role in
            guard role != .power, let number = map.layers[layer].channel(role), channel(number)?.kind == .control,
                seen.insert(number).inserted
            else { return nil }
            return (role, number)
        }
    }

    /// The role channel `number` plays in a layer, with the layer's index; nil for a channel that is
    /// no main control of any layer.
    public func laserRole(channel number: Int) -> (layer: Int, role: LaserLayerMap.Role)? {
        for (index, layer) in (laser?.layers ?? []).enumerated() {
            if let role = LaserLayerMap.Role.allCases.first(where: { layer.channel($0) == number }) { return (index, role) }
        }
        return nil
    }
}

/// How a channel's setting reads on the bench: the user's names where there are some, the profile's
/// words otherwise.
public enum LaserWording {
    /// What `value` of a channel shows: the user's name for it, else the profile's label for its
    /// range (`LaserReadout.describe`).
    public static func value(_ value: UInt8, channel number: Int, definition: ChannelDefinition, names: LaserNames) -> String {
        names.name(channel: number, value: value) ?? LaserReadout.describe(definition, value: value)
    }

    /// How often a list of steps moves on: "every beat", "every bar", "twice a beat".
    public static func pace(everyBeats beats: Double) -> String {
        switch beats {
        case 0.25: return String(localized: "four times a beat")
        case 0.5: return String(localized: "twice a beat")
        case 1: return String(localized: "every beat")
        case 4: return String(localized: "every bar")
        case 8: return String(localized: "every 2 bars")
        case 16: return String(localized: "every 4 bars")
        default: return String(localized: "every \(ControlSetting.beatLabel(beats)) beats")
        }
    }

    /// A setting as one line: "Dolphin", "Dolphin → Star → Tunnel · every bar", "From slow to fast as
    /// Energy rises", "The scene's colour".
    public static func sentence(_ setting: ControlSetting, channel number: Int, definition: ChannelDefinition, names: LaserNames) -> String
    {
        func word(_ v: UInt8) -> String { value(v, channel: number, definition: definition, names: names) }
        switch setting {
        case .fixed(let v):
            return word(v)
        case .steps(let values, let everyBeats):
            // Two steps that show the same thing in a row read as one.
            var words: [String] = []
            for w in values.map(word) where words.last != w { words.append(w) }
            return words.joined(separator: " → ") + " · " + pace(everyBeats: everyBeats)
        case .energy(let low, let high):
            // "Clockwise, slow" and "Clockwise, fast" are one thing at two speeds: say it once.
            let from = word(low), to = word(high)
            if let a = from.range(of: ", ", options: .backwards), let b = to.range(of: ", ", options: .backwards),
                from[..<a.lowerBound] == to[..<b.lowerBound]
            {
                return String(
                    localized:
                        "\(String(from[..<a.lowerBound])), \(String(from[a.upperBound...])) to \(String(to[b.upperBound...])) as Energy rises"
                )
            }
            return String(localized: "From \(from) to \(to) as Energy rises")
        case .sceneColor:
            return String(localized: "The scene's colour")
        }
    }
}
