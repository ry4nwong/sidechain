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
///
/// What a pattern value shows depends on the library of patterns it is in (`LaserPatternSet`), so the
/// names of a pattern channel can belong to one library: its `scope`, the value of the group channel
/// that chooses the library. Names without a scope are those of the first library, and of every
/// channel that has no libraries.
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

    /// A channel (1-based) and, for names that belong to one library of patterns, the library's value.
    struct Key: Hashable, Sendable {
        var channel: Int
        var scope: UInt8?

        /// "4" without a scope, "4@240" with one.
        var saved: String { scope.map { "\(channel)@\($0)" } ?? String(channel) }

        init(channel: Int, scope: UInt8?) {
            self.channel = channel
            self.scope = scope
        }

        /// nil for anything that is not a channel number, alone or followed by "@" and a value 0…255.
        init?(saved: String) {
            let parts = saved.split(separator: "@", omittingEmptySubsequences: false)
            guard let first = parts.first, let channel = Int(first), channel >= 1, parts.count <= 2 else { return nil }
            if parts.count == 2 {
                guard let scope = UInt8(parts[1]) else { return nil }
                self.init(channel: channel, scope: scope)
            } else {
                self.init(channel: channel, scope: nil)
            }
        }
    }

    /// The names by channel and scope: ascending by value, one per value, none empty, no two in a row alike.
    private var bands: [Key: [Entry]]

    public init() { bands = [:] }

    public var isEmpty: Bool { bands.isEmpty }

    /// Channel → its names without a scope.
    public var channels: [Int: [Entry]] {
        var out: [Int: [Entry]] = [:]
        for (key, list) in bands where key.scope == nil { out[key.channel] = list }
        return out
    }

    /// The names of a channel, ascending by value; empty without any.
    public func entries(channel: Int, scope: UInt8? = nil) -> [Entry] { bands[Key(channel: channel, scope: scope)] ?? [] }

    /// The entry whose band `value` falls in: the one with the highest value at or under it.
    public func entry(channel: Int, value: UInt8, scope: UInt8? = nil) -> Entry? {
        entries(channel: channel, scope: scope).last { $0.value <= value }
    }

    /// The name of the band `value` falls in; nil under the first name and for a channel without names.
    public func name(channel: Int, value: UInt8, scope: UInt8? = nil) -> String? {
        entry(channel: channel, value: value, scope: scope)?.name
    }

    /// The values the name at `value` covers; nil where no name reaches.
    public func band(channel: Int, value: UInt8, scope: UInt8? = nil) -> ClosedRange<UInt8>? {
        let list = entries(channel: channel, scope: scope)
        guard let index = list.lastIndex(where: { $0.value <= value }) else { return nil }
        let end = index + 1 < list.count ? list[index + 1].value - 1 : 255
        return list[index].value...end
    }

    /// Where the next name starts (`direction` above 0) or the one before the current value starts
    /// (below 0): what one step lands on when a channel is walked name by name. nil at the last name
    /// in that direction, and for a channel without names.
    public func neighbour(of value: UInt8, channel: Int, scope: UInt8? = nil, direction: Int) -> UInt8? {
        let list = entries(channel: channel, scope: scope)
        return direction >= 0 ? list.first { $0.value > value }?.value : list.last { $0.value < value }?.value
    }

    /// Gives the band that starts at `value` the name `name`: a new band from there on, or another
    /// name for the band that already starts there. A name that is empty once it is cleaned removes
    /// the band that starts at `value` (the values go back to the name before it, if any).
    ///
    /// Two bands in a row with the same name are one band: naming a value what the values before it
    /// are already called adds nothing, so the same name given value after value stays one entry.
    public mutating func setName(_ name: String, channel: Int, value: UInt8, scope: UInt8? = nil) {
        guard channel >= 1 else { return }
        let key = Key(channel: channel, scope: scope)
        var list = bands[key] ?? []
        list.removeAll { $0.value == value }
        let clean = Self.cleanName(name)
        if !clean.isEmpty { list.append(Entry(value: value, name: clean)) }
        list.sort { $0.value < $1.value }
        var merged: [Entry] = []
        for entry in list where merged.last?.name != entry.name { merged.append(entry) }
        bands[key] = merged.isEmpty ? nil : merged
    }

    /// Removes the name of the band `value` falls in, wherever in the band the value is.
    public mutating func removeName(channel: Int, value: UInt8, scope: UInt8? = nil) {
        guard let entry = entry(channel: channel, value: value, scope: scope) else { return }
        setName("", channel: channel, value: entry.value, scope: scope)
    }

    /// Trimmed single-line name, at most `maxNameLength` characters; "" when nothing is left.
    public static func cleanName(_ raw: String) -> String {
        let words = raw.split(whereSeparator: { $0.isWhitespace || $0.isNewline })
        return String(words.joined(separator: " ").prefix(maxNameLength)).trimmingCharacters(in: .whitespaces)
    }

    /// The same names with the rules of this type applied: clean names, none empty, one per value
    /// (the last one written wins), ascending, no two in a row alike, no channel under 1.
    public var sanitized: LaserNames {
        var out = LaserNames()
        for (key, list) in bands where key.channel >= 1 {
            for entry in list { out.setName(entry.name, channel: key.channel, value: entry.value, scope: key.scope) }
        }
        return out
    }

    // MARK: Codable

    /// Saved as `{"4": [{"value": 0, "name": "Dolphin"}, …], "4@240": […]}`: the channel number as the
    /// key, followed by "@" and the library's value for names that belong to one library.
    private struct SavedKey: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { stringValue = String(intValue) }
    }

    /// An entry that may fail to decode without failing its list.
    private struct Lossy: Decodable {
        var entry: Entry?
        init(from decoder: Decoder) throws { entry = try? Entry(from: decoder) }
    }

    /// Tolerant: a key that is not a channel, a list that is not a list and an entry that does not
    /// decode are skipped, the rest is read.
    public init(from decoder: Decoder) throws {
        var names = LaserNames()
        if let container = try? decoder.container(keyedBy: SavedKey.self) {
            for saved in container.allKeys {
                guard let key = Key(saved: saved.stringValue), let list = try? container.decode([Lossy].self, forKey: saved) else {
                    continue
                }
                for entry in list.compactMap(\.entry) {
                    names.setName(entry.name, channel: key.channel, value: entry.value, scope: key.scope)
                }
            }
        }
        self = names
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: SavedKey.self)
        let keys = bands.keys.sorted {
            ($0.channel, Int($0.scope ?? 0), $0.scope == nil ? 0 : 1) < ($1.channel, Int($1.scope ?? 0), $1.scope == nil ? 0 : 1)
        }
        for key in keys {
            try container.encode(bands[key] ?? [], forKey: SavedKey(stringValue: key.saved))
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

/// What a channel's values mean right now on the bench: for the pattern channel of a layer with
/// libraries of patterns, the library the group channel has chosen.
public struct LaserContext: Equatable, Sendable {
    /// The library the pattern channel is in; nil for every other channel and for a layer without libraries.
    public var library: LaserPatternSet?
    /// The scope of the channel's names (`LaserNames`): the library's value, or nil for the first
    /// library and for every channel without libraries.
    public var scope: UInt8?

    public static let none = LaserContext(library: nil, scope: nil)

    public init(library: LaserPatternSet?, scope: UInt8?) {
        self.library = library
        self.scope = scope
    }

    /// The highest value worth stepping to: the last pattern of the library, 255 otherwise.
    public var lastValue: UInt8 { library?.lastPattern ?? 255 }
}

extension FixtureProfile {
    /// The context of channel `number` given what the other channels send (`value(channel)`): for the
    /// pattern channel of a layer whose profile lists libraries, the library its group channel chooses.
    public func laserContext(channel number: Int, value: (Int) -> UInt8) -> LaserContext {
        for layer in laser?.layers ?? [] where layer.pattern == number {
            guard let group = layer.group, let library = layer.patternSet(group: value(group)) else { continue }
            return LaserContext(library: library, scope: library.value == layer.patternSets.first?.value ? nil : library.value)
        }
        return .none
    }
}

/// How a channel's setting reads on the bench: the user's names where there are some, the profile's
/// words otherwise.
public enum LaserWording {
    /// What `value` of a channel shows: the user's name for it; else, for a pattern, its library and
    /// number ("Shapes 35"); else the profile's label for its range (`LaserReadout.describe`).
    public static func value(
        _ value: UInt8, channel number: Int, definition: ChannelDefinition, names: LaserNames, context: LaserContext = .none
    ) -> String {
        if let name = names.name(channel: number, value: value, scope: context.scope) { return name }
        if let library = context.library { return "\(library.name) \(value)" }
        return LaserReadout.describe(definition, value: value)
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

    /// A setting as one line: "Dolphin", "Dolphin → Star → Tunnel · every bar", "Slides 0 → 127 · every
    /// beat", "From slow to fast as Energy rises", "The scene's colour".
    public static func sentence(
        _ setting: ControlSetting, channel number: Int, definition: ChannelDefinition, names: LaserNames, context: LaserContext = .none
    ) -> String {
        func word(_ v: UInt8) -> String { value(v, channel: number, definition: definition, names: names, context: context) }
        /// Two steps that show the same thing in a row read as one.
        func chain(_ values: [UInt8]) -> String {
            var words: [String] = []
            for w in values.map(word) where words.last != w { words.append(w) }
            return words.joined(separator: " → ")
        }
        switch setting {
        case .fixed(let v):
            return word(v)
        case .steps(let values, let everyBeats):
            return chain(values) + " · " + pace(everyBeats: everyBeats)
        case .glide(let values, let everyBeats):
            // A slide is about where it goes, so its stops read as numbers when they share one name.
            let stops = Set(values.map(word)).count > 1 ? chain(values) : values.map { String($0) }.joined(separator: " → ")
            return String(localized: "Slides \(stops) · \(pace(everyBeats: everyBeats))")
        case .energy(let low, let high):
            // "Clockwise, slow" and "Clockwise, fast" are one thing at two speeds: say it once.
            let from = word(low), to = word(high)
            if let a = from.range(of: ", ", options: .backwards), let b = to.range(of: ", ", options: .backwards),
                from[..<a.lowerBound] == to[..<b.lowerBound]
            {
                let stem = String(from[..<a.lowerBound]), slow = String(from[a.upperBound...]), fast = String(to[b.upperBound...])
                return String(localized: "\(stem), \(slow) to \(fast) as Energy rises")
            }
            return String(localized: "From \(from) to \(to) as Energy rises")
        case .sceneColor:
            return String(localized: "The scene's colour")
        }
    }
}
