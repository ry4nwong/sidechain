import Foundation

// The pure logic behind the Laser panel and the laser bench of the app: which range a value falls in,
// what a laser is doing in words, and the small edits the bench makes to a look. Nothing here runs on
// the 30 Hz path.

// MARK: - Channel ranges

extension ChannelDefinition {
    /// The range `value` falls in; nil when the channel has no ranges or none covers the value. A range
    /// written backwards (`from` above `to`) still matches.
    public func range(for value: UInt8) -> ChannelRange? {
        ranges?.first { min($0.from, $0.to) <= value && value <= max($0.from, $0.to) }
    }

    /// The label of the range `value` falls in, "" without one.
    public func label(for value: UInt8) -> String { range(for: value)?.label ?? "" }

    /// The value a new step of a "steps on the beat" list starts from, after a step at `value`: the start
    /// of the next range when the channel has several (the next group, colour or kind of movement, the
    /// first again after the last), otherwise the next value (one pattern per value), 0 after 255.
    public func nextStepValue(after value: UInt8) -> UInt8 {
        guard let ranges, ranges.count > 1, let current = range(for: value) else { return value &+ 1 }
        let starts = ranges.map { min($0.from, $0.to) }.sorted()
        let end = max(current.from, current.to)
        return starts.first { $0 > end } ?? starts.first ?? 0
    }
}

extension FixtureProfile {
    /// Channel `number` (1-based), nil outside the profile.
    public func channel(_ number: Int) -> ChannelDefinition? {
        number >= 1 && number <= channels.count ? channels[number - 1] : nil
    }

    private func isControl(_ number: Int) -> Bool { channel(number)?.kind == .control }

    /// The channels of layer `layer` (0-based) the bench shows first, in this order: on/off, pattern group,
    /// pattern, colour, zoom, rotation, move X, move Y. Channels the layer or the profile lacks, and
    /// channels that are not controls, are left out. Empty without a `laser` map.
    public func laserMainChannels(layer: Int) -> [Int] {
        guard let map = laser, layer >= 0, layer < map.layers.count else { return [] }
        let l = map.layers[layer]
        let listed: [Int?] = [l.power, l.group, l.pattern, l.color, l.zoom, l.rotation, l.moveX, l.moveY]
        var seen = Set<Int>()
        return listed.compactMap { $0 }.filter { isControl($0) && seen.insert($0).inserted }
    }

    /// Every control channel that is not a main control of any layer, ascending.
    public var laserOtherChannels: [Int] {
        var main = Set<Int>()
        for layer in (laser?.layers ?? []).indices { main.formUnion(laserMainChannels(layer: layer)) }
        return channels.indices.map { $0 + 1 }.filter { isControl($0) && !main.contains($0) }
    }

    /// The colour channels of the layers: the only ones that can follow the scene's colour.
    public var laserColorChannels: Set<Int> {
        Set((laser?.layers ?? []).compactMap(\.color).filter(isControl))
    }

    /// What the on/off switch of a gate channel writes for "on": the channel's default; for a channel
    /// that is off by default (layer B of the L2600) the default of another gate channel that is on, as
    /// the layers share their on/off values; 255 when the profile has none.
    public func gateOnValue(channel number: Int) -> UInt8 {
        if let own = channel(number)?.value, own > 0 { return own }
        return channels.first { $0.kind == .control && $0.gate == true && $0.value > 0 }?.value ?? 255
    }
}

// MARK: - Readout in words

/// How fast an animated value is, from where it sits in its range.
public enum LaserSpeed: Equatable, Sendable {
    case slow, medium, fast

    /// `fraction` 0…1 of the way through a "slow to fast" range, split in thirds.
    public init(fraction: Double) {
        guard fraction.isFinite else {
            self = .slow
            return
        }
        self = fraction < 1.0 / 3 ? .slow : (fraction < 2.0 / 3 ? .medium : .fast)
    }

    public var word: String {
        switch self {
        case .slow: return String(localized: "slow")
        case .medium: return String(localized: "medium")
        case .fast: return String(localized: "fast")
        }
    }
}

/// What a laser is doing now, in words, from its composed bytes and its profile: one entry per lit layer.
/// For the Laser panel. The words come from the profile's range labels.
public struct LaserReadout: Equatable, Sendable {
    public struct Item: Equatable, Sendable {
        /// "Zoom", "Rotation", "Move X", "Move Y".
        public var name: String
        /// "clockwise, fast".
        public var text: String

        public init(name: String, text: String) {
            self.name = name
            self.text = text
        }
    }

    public struct Layer: Equatable, Sendable {
        /// "Layer A", "Layer B"…
        public var title: String
        /// What the on/off channel selects: "Manual", "Auto program"…
        public var mode: String
        /// "Pattern 12 · group 3" ("Pattern 12" for a layer without a group channel).
        public var pattern: String
        /// "Red", "Original colour", "Whole pattern cycles seven colours, fast"; "" without a colour channel.
        public var color: String
        /// Zoom, rotation and movement, for the channels the layer has.
        public var motion: [Item]
    }

    /// The lit layers, in the profile's order. Empty while the laser is dark.
    public var layers: [Layer]

    public static let empty = LaserReadout(layers: [])

    public init(layers: [Layer]) { self.layers = layers }

    /// `bytes[0]` = channel 1, as in `FixtureVisual.channels`. A profile without a `laser` map, and bytes
    /// that light no layer, give an empty readout.
    public init(profile: FixtureProfile, bytes: [UInt8]) {
        guard let map = profile.laser else {
            layers = []
            return
        }
        func byte(_ channel: Int?) -> UInt8? {
            guard let channel, channel >= 1, channel <= bytes.count else { return nil }
            return bytes[channel - 1]
        }
        func words(_ channel: Int?) -> String? {
            guard let channel, let definition = profile.channel(channel), let value = byte(channel) else { return nil }
            return Self.describe(definition, value: value)
        }
        let states = map.states(bytes: bytes)
        var lit: [Layer] = []
        for (index, layer) in map.layers.enumerated() where index < states.count && states[index].on {
            let state = states[index]
            var pattern = String(localized: "Pattern \(String(describing: state.pattern))")
            if layer.group != nil { pattern += " · " + String(localized: "group \(String(describing: state.group))") }
            var motion: [Item] = []
            let moving: [(String, Int?)] = [
                (String(localized: "Zoom"), layer.zoom), (String(localized: "Rotation"), layer.rotation),
                (String(localized: "Move X"), layer.moveX), (String(localized: "Move Y"), layer.moveY),
            ]
            for (name, channel) in moving {
                if let text = words(channel) { motion.append(Item(name: name, text: Self.lowercasedFirst(text))) }
            }
            lit.append(
                Layer(
                    title: Self.layerTitle(index), mode: words(layer.power) ?? "", pattern: pattern,
                    color: words(layer.color) ?? "", motion: motion))
        }
        layers = lit
    }

    /// "Layer A", "Layer B"… ("Layer 27" past Z).
    public static func layerTitle(_ index: Int) -> String {
        let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        let name = index >= 0 && index < letters.count ? String(letters[index]) : String(index + 1)
        return String(localized: "Layer \(name)")
    }

    /// The ending a profile gives the label of a range whose speed rises with the value.
    static let speedSuffix = ", slow to fast"

    /// A channel's value in words: the label of its range without a note in brackets at the end
    /// ("White (unclear in manual)" → "White"); for a range labelled "…, slow to fast" the ending is
    /// replaced by where the value sits in the range ("Clockwise, fast"). "Value 7" without a range.
    public static func describe(_ channel: ChannelDefinition, value: UInt8) -> String {
        guard let range = channel.range(for: value) else { return String(localized: "Value \(String(describing: value))") }
        let label = withoutNote(range.label)
        guard label.lowercased().hasSuffix(speedSuffix) else { return label }
        let low = Double(min(range.from, range.to)), high = Double(max(range.from, range.to))
        let fraction = high > low ? (Double(value) - low) / (high - low) : 0
        return String(label.dropLast(speedSuffix.count)) + ", " + LaserSpeed(fraction: fraction).word
    }

    /// The label without a trailing note in brackets.
    static func withoutNote(_ label: String) -> String {
        guard label.hasSuffix(")"), let open = label.lastIndex(of: "(") else { return label }
        let short = label[..<open].trimmingCharacters(in: .whitespaces)
        return short.isEmpty ? label : short
    }

    static func lowercasedFirst(_ text: String) -> String {
        guard let first = text.first else { return text }
        return first.lowercased() + text.dropFirst()
    }
}

// MARK: - Editing a setting on the bench

extension ControlSetting {
    /// The ways the bench offers to set a channel.
    public enum Mode: String, CaseIterable, Identifiable, Sendable {
        case fixed, steps, glide, loop, energy, sceneColor
        public var id: String { rawValue }
    }

    public var mode: Mode {
        switch self {
        case .fixed: return .fixed
        case .steps: return .steps
        case .glide: return .glide
        case .loop: return .loop
        case .energy: return .energy
        case .sceneColor: return .sceneColor
        }
    }

    /// Step lengths the bench offers, in beats.
    public static let beatOptions: [Double] = [0.25, 0.5, 1, 2, 4, 8, 16]
    /// The longest step list the bench builds.
    public static let maxSteps = 16

    /// "¼", "½", "1", "2"… for a step length in beats.
    public static func beatLabel(_ beats: Double) -> String {
        if beats == 0.25 { return "¼" }
        if beats == 0.5 { return "½" }
        if beats.isFinite, beats == beats.rounded(), abs(beats) < 1e6 { return String(Int(beats)) }
        return String(beats)
    }

    /// The offered step length nearest to `beats` (the shorter one of two equally near); 1 for a
    /// length that is not finite.
    public static func nearestBeatOption(_ beats: Double) -> Double {
        guard beats.isFinite else { return 1 }
        var best = 1.0
        var bestDistance = Double.infinity
        for option in beatOptions {
            let distance = abs(option - beats)
            if distance < bestDistance {
                bestDistance = distance
                best = option
            }
        }
        return best
    }

    /// This setting in another mode, starting from what the channel sends now (`value`), so the laser
    /// does not jump when the mode changes:
    /// - fixed: `value`.
    /// - steps: `value` and the next step value of the channel, one step per beat.
    /// - glide: from `value` to the end of its range and back, one beat each way.
    /// - loop: the whole of the range `value` is in, from its start to its end, in a bar: for an angle
    ///   that is one turn a bar.
    /// - Steps, a slide and a loop are three ways through one list: one that becomes another keeps its
    ///   list and its pace.
    /// - energy: from `value` up to the end of its range ("faster on the drop"); from the start of the
    ///   range when `value` is already its end.
    /// The same mode returns the setting unchanged.
    public func converted(to mode: Mode, current value: UInt8, channel: ChannelDefinition) -> ControlSetting {
        guard mode != self.mode else { return self }
        switch mode {
        case .fixed:
            return .fixed(value)
        case .steps:
            if let list { return .steps(values: list.values, everyBeats: list.everyBeats) }
            return .steps(values: [value, channel.nextStepValue(after: value)], everyBeats: 1)
        case .glide:
            if let list { return .glide(values: list.values, everyBeats: list.everyBeats) }
            guard let range = channel.range(for: value) else { return .glide(values: [value, value], everyBeats: 1) }
            let low = min(range.from, range.to), high = max(range.from, range.to)
            return .glide(values: [value, value < high ? high : low], everyBeats: 1)
        case .loop:
            if let list { return .loop(values: list.values, everyBeats: list.everyBeats) }
            guard let range = channel.range(for: value) else { return .loop(values: [value, value], everyBeats: 4) }
            return .loop(values: [min(range.from, range.to), max(range.from, range.to)], everyBeats: 4)
        case .energy:
            guard let range = channel.range(for: value) else { return .energy(low: value, high: value) }
            let low = min(range.from, range.to), high = max(range.from, range.to)
            return .energy(low: value < high ? value : low, high: high)
        case .sceneColor:
            return .sceneColor
        }
    }

    /// The list of a step list, a slide or a loop, with its pace; nil for the other modes.
    private var list: (values: [UInt8], everyBeats: Double)? {
        switch self {
        case .steps(let values, let everyBeats), .glide(let values, let everyBeats), .loop(let values, let everyBeats):
            return (values, everyBeats)
        default: return nil
        }
    }

    /// This setting with another list and pace: steps stay steps, a slide a slide and a loop a loop.
    private func withList(_ values: [UInt8], _ everyBeats: Double) -> ControlSetting {
        switch self {
        case .glide: return .glide(values: values, everyBeats: everyBeats)
        case .loop: return .loop(values: values, everyBeats: everyBeats)
        default: return .steps(values: values, everyBeats: everyBeats)
        }
    }

    /// The values of a step list, a slide or a loop; empty for the other modes.
    public var stepValues: [UInt8] { list?.values ?? [] }

    /// One more step at the end (see `ChannelDefinition.nextStepValue`), up to `maxSteps`. Other modes are unchanged.
    public func addingStep(channel: ChannelDefinition) -> ControlSetting {
        guard let list, list.values.count < Self.maxSteps else { return self }
        var values = list.values
        values.append(values.last.map { channel.nextStepValue(after: $0) } ?? channel.value)
        return withList(values, list.everyBeats)
    }

    /// Without the step at `index`; the last step stays. Other modes are unchanged.
    public func removingStep(at index: Int) -> ControlSetting {
        guard let list, list.values.count > 1, list.values.indices.contains(index) else { return self }
        var values = list.values
        values.remove(at: index)
        return withList(values, list.everyBeats)
    }

    /// The step at `index` set to `value`, kept inside 0…255. Other modes are unchanged.
    public func settingStep(at index: Int, to value: Int) -> ControlSetting {
        guard let list, list.values.indices.contains(index) else { return self }
        var values = list.values
        values[index] = UInt8(min(255, max(0, value)))
        return withList(values, list.everyBeats)
    }

    /// This setting for a control whose values end at `last` (a pattern in a library with fewer than 256
    /// patterns): every value above `last` goes back to 0, the first one, in whatever mode it is, a fixed
    /// value, a step or stop of a list, or an end of an Energy range. The scene's colour is unchanged.
    public func limited(to last: UInt8) -> ControlSetting {
        func fit(_ value: UInt8) -> UInt8 { value > last ? 0 : value }
        switch self {
        case .fixed(let value): return .fixed(fit(value))
        case .steps(let values, let everyBeats): return .steps(values: values.map(fit), everyBeats: everyBeats)
        case .glide(let values, let everyBeats): return .glide(values: values.map(fit), everyBeats: everyBeats)
        case .loop(let values, let everyBeats): return .loop(values: values.map(fit), everyBeats: everyBeats)
        case .energy(let low, let high): return .energy(low: fit(low), high: fit(high))
        case .sceneColor: return .sceneColor
        }
    }

    /// The step list or slide with another length per step. A length that is not positive and finite is ignored.
    public func withEveryBeats(_ beats: Double) -> ControlSetting {
        guard let list, beats.isFinite, beats > 0 else { return self }
        return withList(list.values, beats)
    }
}

// MARK: - Editing a look on the bench

extension LaserLook {
    /// How the look sets `channel` (1-based), as the bench shows it: its own setting, or fixed at the
    /// profile's default for a channel it does not mention (0 for a channel the profile lacks).
    public func setting(channel: Int, profile: FixtureProfile) -> ControlSetting {
        controls[channel] ?? .fixed(profile.channel(channel)?.value ?? 0)
    }

    /// Stores a channel's setting. Fixed at the profile's default needs no entry and removes it, so a
    /// look only lists what it changes. A channel the profile lacks is not stored.
    public mutating func set(_ setting: ControlSetting, channel: Int, profile: FixtureProfile) {
        guard let definition = profile.channel(channel) else { return }
        controls[channel] = setting == .fixed(definition.value) ? nil : setting
    }

    /// The bytes the bench sends for this look: rendered like `bytes`, but always lit and with the look's
    /// own gate ignored, so a look set to "Off" or "On while the scene is lit" can still be seen while it
    /// is edited. An on/off channel the look itself sets to 0 stays 0. The scene colour on the bench is
    /// white unless one is given.
    public func benchBytes(
        profile: FixtureProfile, beat: Double, energy: Double, sceneColor: LightColor = LightColor(1, 1, 1)
    ) -> [UInt8] {
        var open = self
        open.gate = .always
        return open.bytes(profile: profile, beat: beat, energy: energy, sceneColor: sceneColor, lit: true)
    }
}
