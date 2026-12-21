import Foundation

/// When a look lets the laser's on/off (`gate`) channels open. The engine turns this into the `lit`
/// argument of `LaserLook.bytes`.
public enum LaserGate: String, Codable, Sendable {
    /// On whenever the show runs (still off on stop, master 0 and blackout).
    case always
    /// On while the laser's group is lit by the scene.
    case followScene
    /// Never on.
    case off
}

/// How a look sets one control channel.
///
/// JSON: a small object with one tag, `{"fixed": 200}`, `{"steps": {"values": [0, 4, 8], "everyBeats": 4}}`,
/// `{"glide": {…}}` and `{"loop": {…}}` with the same two keys as steps, `{"energy": {"low": 128, "high": 159}}`
/// or `{"sceneColor": true}`.
public enum ControlSetting: Codable, Equatable, Sendable {
    /// Always this byte.
    case fixed(UInt8)
    /// Steps through `values`, one every `everyBeats` beats (beam switching).
    case steps(values: [UInt8], everyBeats: Double)
    /// Slides through `values`: at each one on the beat like `steps`, and on the way to the next one
    /// in between, so a position moves instead of jumping. From the last value it slides back to the
    /// first: two values are a movement there and back.
    case glide(values: [UInt8], everyBeats: Double)
    /// Slides through `values` like `glide`, but after the last value it starts again at the first
    /// instead of sliding back: two values are a movement that runs one way round and round. For a
    /// control whose two ends show the same thing (an angle: 0 and a full turn), that is a steady spin.
    case loop(values: [UInt8], everyBeats: Double)
    /// `low` at Energy 0 up to `high` at Energy 1 (`low` may be above `high`).
    case energy(low: UInt8, high: UInt8)
    /// The profile's fixed colour nearest to the scene's colour.
    case sceneColor

    private enum CodingKeys: String, CodingKey { case fixed, steps, glide, loop, energy, sceneColor }
    private enum StepsKeys: String, CodingKey { case values, everyBeats }
    private enum EnergyKeys: String, CodingKey { case low, high }

    /// Throws for an unknown tag or a malformed value; `LaserLook` skips such an entry.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if c.contains(.fixed) {
            self = .fixed(try c.decode(UInt8.self, forKey: .fixed))
        } else if c.contains(.steps) {
            let s = try c.nestedContainer(keyedBy: StepsKeys.self, forKey: .steps)
            let values = try s.decode([UInt8].self, forKey: .values)
            let every = (try? s.decodeIfPresent(Double.self, forKey: .everyBeats)) ?? 1
            self = .steps(values: values, everyBeats: every)
        } else if c.contains(.glide) {
            let s = try c.nestedContainer(keyedBy: StepsKeys.self, forKey: .glide)
            let values = try s.decode([UInt8].self, forKey: .values)
            let every = (try? s.decodeIfPresent(Double.self, forKey: .everyBeats)) ?? 1
            self = .glide(values: values, everyBeats: every)
        } else if c.contains(.loop) {
            let s = try c.nestedContainer(keyedBy: StepsKeys.self, forKey: .loop)
            let values = try s.decode([UInt8].self, forKey: .values)
            let every = (try? s.decodeIfPresent(Double.self, forKey: .everyBeats)) ?? 1
            self = .loop(values: values, everyBeats: every)
        } else if c.contains(.energy) {
            let e = try c.nestedContainer(keyedBy: EnergyKeys.self, forKey: .energy)
            self = .energy(low: try e.decode(UInt8.self, forKey: .low), high: try e.decode(UInt8.self, forKey: .high))
        } else if (try? c.decode(Bool.self, forKey: .sceneColor)) == true {
            self = .sceneColor
        } else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Unknown control setting"))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .fixed(let value):
            try c.encode(value, forKey: .fixed)
        case .steps(let values, let everyBeats):
            var s = c.nestedContainer(keyedBy: StepsKeys.self, forKey: .steps)
            try s.encode(values, forKey: .values)
            // JSON has no NaN or infinity: a broken length is written as one beat.
            try s.encode(everyBeats.isFinite ? everyBeats : 1, forKey: .everyBeats)
        case .glide(let values, let everyBeats):
            var s = c.nestedContainer(keyedBy: StepsKeys.self, forKey: .glide)
            try s.encode(values, forKey: .values)
            try s.encode(everyBeats.isFinite ? everyBeats : 1, forKey: .everyBeats)
        case .loop(let values, let everyBeats):
            var s = c.nestedContainer(keyedBy: StepsKeys.self, forKey: .loop)
            try s.encode(values, forKey: .values)
            try s.encode(everyBeats.isFinite ? everyBeats : 1, forKey: .everyBeats)
        case .energy(let low, let high):
            var e = c.nestedContainer(keyedBy: EnergyKeys.self, forKey: .energy)
            try e.encode(low, forKey: .low)
            try e.encode(high, forKey: .high)
        case .sceneColor:
            try c.encode(true, forKey: .sceneColor)
        }
    }
}

/// A named set of control-channel settings for a laser: which pattern, colour, zoom and rotation it
/// shows and how they follow the beat and the Energy. Pure data; `bytes` renders one frame.
///
/// JSON: `{"id": "…", "name": "Drop", "gate": "always", "controls": {"4": {"fixed": 12}, …}}`. The keys of
/// `controls` are 1-based channel numbers as strings. Decoding is tolerant: only `id` is required, an
/// unknown gate follows the scene, and an entry with a bad key (not 1…512) or a bad setting is skipped.
public struct LaserLook: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var gate: LaserGate
    /// Key = 1-based channel number of the profile. Channels without an entry send the profile default.
    public var controls: [Int: ControlSetting]

    public init(id: UUID = UUID(), name: String, gate: LaserGate = .followScene, controls: [Int: ControlSetting] = [:]) {
        self.id = id
        self.name = name
        self.gate = gate
        self.controls = controls
    }

    // MARK: Rendering

    /// One byte per channel of `profile` for this frame, to pass to `DMXComposer` as the fixture's controls.
    ///
    /// - `.control` channels: this look's setting, or the channel's default `value` without one.
    ///   Other channels are 0 (the composer never reads them).
    /// - `gate` channels are 0 when `lit` is false or the look's gate is `.off`.
    /// - `beat` is the musical beat (any sign); `energy` is 0…1; `sceneColor` is the colour the scene
    ///   gives the laser's group.
    ///
    /// Runs on the 30 Hz path once per laser: one array allocation, no other heap use.
    public func bytes(profile: FixtureProfile, beat: Double, energy: Double, sceneColor: LightColor, lit: Bool) -> [UInt8] {
        let channels = profile.channels
        var out = [UInt8](repeating: 0, count: channels.count)
        let closed = !lit || gate == .off
        let level = clamp01(energy)
        var colorSearched = false
        var colorValue: UInt8?
        for index in channels.indices {
            let channel = channels[index]
            guard channel.kind == .control else { continue }
            if closed, channel.gate == true { continue }
            var value = channel.value
            if let setting = controls[index + 1] {
                switch setting {
                case .fixed(let fixed):
                    value = fixed
                case .steps(let values, let everyBeats):
                    if !values.isEmpty { value = values[Self.stepIndex(beat: beat, everyBeats: everyBeats, count: values.count)] }
                case .glide(let values, let everyBeats):
                    if !values.isEmpty { value = Self.glideValue(values, beat: beat, everyBeats: everyBeats) }
                case .loop(let values, let everyBeats):
                    if !values.isEmpty { value = Self.loopValue(values, beat: beat, everyBeats: everyBeats) }
                case .energy(let low, let high):
                    let span = Double(high) - Double(low)
                    let mixed = (Double(low) + span * level).rounded()
                    value = UInt8(min(255, max(0, mixed)))
                case .sceneColor:
                    if !colorSearched {
                        colorSearched = true
                        colorValue = profile.laser.flatMap { Self.nearestColor(to: sceneColor, in: $0.colors) }
                    }
                    if let colorValue { value = colorValue }
                }
            }
            out[index] = value
        }
        return out
    }

    /// Where a slide through `values` is at `beat`: on `values[i]` when step i begins, and from there in a
    /// straight line to the next value (the first after the last) by the time the next step begins.
    /// The first value for a list of one, a length that is not positive, or numbers that are not finite.
    static func glideValue(_ values: [UInt8], beat: Double, everyBeats: Double) -> UInt8 {
        guard let first = values.first else { return 0 }
        guard values.count > 1, beat.isFinite, everyBeats.isFinite, everyBeats > 0 else { return first }
        let position = beat / everyBeats
        let whole = position.rounded(.down)
        guard whole.isFinite, abs(whole) < 9e15 else { return first }
        let index = stepIndex(beat: beat, everyBeats: everyBeats, count: values.count)
        let from = Double(values[index]), to = Double(values[(index + 1) % values.count])
        return UInt8(min(255, max(0, (from + (to - from) * (position - whole)).rounded())))
    }

    /// Where a loop through `values` is at `beat`: it slides from each value to the next, `everyBeats`
    /// beats for each, and from the last value it is back on the first at once. So a list of n values is
    /// n − 1 slides, and the whole round takes (n − 1) × `everyBeats` beats. The first value for a list
    /// of one, a length that is not positive, or numbers that are not finite.
    static func loopValue(_ values: [UInt8], beat: Double, everyBeats: Double) -> UInt8 {
        guard let first = values.first else { return 0 }
        guard values.count > 1, beat.isFinite, everyBeats.isFinite, everyBeats > 0 else { return first }
        let position = beat / everyBeats
        let whole = position.rounded(.down)
        guard whole.isFinite, abs(whole) < 9e15 else { return first }
        let index = stepIndex(beat: beat, everyBeats: everyBeats, count: values.count - 1)
        let from = Double(values[index]), to = Double(values[index + 1])
        return UInt8(min(255, max(0, (from + (to - from) * (position - whole)).rounded())))
    }

    /// Which of `count` steps is current: `floor(beat / everyBeats)` modulo `count`, counting backwards for
    /// negative beats. 0 for a list of one, a length that is not positive, or numbers that are not finite.
    static func stepIndex(beat: Double, everyBeats: Double, count: Int) -> Int {
        guard count > 1, beat.isFinite, everyBeats.isFinite, everyBeats > 0 else { return 0 }
        let step = (beat / everyBeats).rounded(.down)
        guard step.isFinite, abs(step) < 9e15 else { return 0 }
        let remainder = Int(step) % count
        return remainder < 0 ? remainder + count : remainder
    }

    /// The value of the option whose colour is nearest to `color` by RGB distance, comparing hues: the
    /// colour is first scaled to full brightness (its white emitter counts as white), so a dim red still
    /// picks red. nil for an empty table and for a colour that is not finite or darker than 2 %, where
    /// there is no hue to follow. The first option wins a tie.
    static func nearestColor(to color: LightColor, in options: [LaserColorOption]) -> UInt8? {
        guard color.isFinite, !options.isEmpty else { return nil }
        let white = max(0, color.w)
        let r = max(0, color.r) + white
        let g = max(0, color.g) + white
        let b = max(0, color.b) + white
        let peak = max(r, g, b)
        guard peak >= 0.02 else { return nil }
        let nr = r / peak, ng = g / peak, nb = b / peak
        var best: UInt8?
        var bestDistance = Double.infinity
        for option in options {
            let dr = option.r - nr, dg = option.g - ng, db = option.b - nb
            let distance = dr * dr + dg * dg + db * db
            if distance < bestDistance {
                bestDistance = distance
                best = option.value
            }
        }
        return best
    }

    // MARK: Starter looks

    /// The looks a new installation starts with, written for the Ehaho L2600 in 34-channel mode
    /// (`ehaho.l2600-34ch`), layer A only: CH3 pattern type, CH4 pattern, CH5 size, CH6 angle, CH7 position
    /// sideways, CH12 colour. Their ids never change.
    ///
    /// What they rely on was seen on the real unit:
    /// - Its Shapes library (CH3 at 240), of which shape 20 and shape 35, a row of dots, are known. The
    ///   cartoon animations of the other library are too slow to read in a drop.
    /// - The unit moves nothing by itself: the values above 127 that the manual gives for turning,
    ///   zooming and moving leave the picture standing. So every movement here is made by sending a new
    ///   angle, position or size frame after frame (`glide`, `loop`). 0…127 of CH6 is one full turn
    ///   (counter-clockwise), so a loop over it is a steady spin without a jump.
    /// - Nothing moves up or down (CH8 is left alone): the picture stays at its height.
    ///
    /// 1 Calm, 2 Groove and 3 Drop are the looks of the first pads; 4 Off keeps the laser dark; 5…9 are
    /// more looks for a drop, each with one kind of movement, to choose between under a pad.
    public static let starters: [LaserLook] = [
        // One shape in the scene's colour, a slow turn: once round in four bars.
        LaserLook(
            id: starterID(1), name: "Calm", gate: .followScene,
            controls: [3: .fixed(shapes), 4: .fixed(20), 6: .loop(values: turn, everyBeats: 16), 12: .sceneColor]),
        // The shape and the row of dots in turn, a bar each, in the scene's colour, once round in two bars.
        LaserLook(
            id: starterID(2), name: "Groove", gate: .followScene,
            controls: [
                3: .fixed(shapes),
                4: .steps(values: [20, 35], everyBeats: 4),
                6: .loop(values: turn, everyBeats: 8),
                12: .sceneColor,
            ]),
        // The shape spinning, once round every two beats, while it slides from side to side, a crossing
        // every two beats, in seven colours. Always on while the show runs.
        LaserLook(
            id: starterID(3), name: "Drop", gate: .always,
            controls: [
                3: .fixed(shapes),
                4: .fixed(20),
                6: .loop(values: turn, everyBeats: 2),
                7: .glide(values: [0, 127], everyBeats: 2),
                12: .fixed(rainbow),
            ]),
        // No laser at all: for the pads that should leave the room to the other lights.
        LaserLook(id: starterID(4), name: "Off", gate: .off, controls: [:]),
        // The row of dots sliding from side to side, a crossing every beat.
        LaserLook(
            id: starterID(5), name: "Dots sweep", gate: .always,
            controls: [3: .fixed(shapes), 4: .fixed(35), 7: .glide(values: [0, 127], everyBeats: 1), 12: .fixed(rainbow)]),
        // The row of dots running one way: across in two beats, then from the start again.
        LaserLook(
            id: starterID(6), name: "Dots run", gate: .always,
            controls: [3: .fixed(shapes), 4: .fixed(35), 7: .loop(values: [0, 127], everyBeats: 2), 12: .fixed(rainbow)]),
        // The shape spinning, once round every two beats.
        LaserLook(
            id: starterID(7), name: "Shape spin", gate: .always,
            controls: [3: .fixed(shapes), 4: .fixed(20), 6: .loop(values: turn, everyBeats: 2), 12: .fixed(rainbow)]),
        // The shape sliding from side to side, a crossing every beat.
        LaserLook(
            id: starterID(8), name: "Shape sweep", gate: .always,
            controls: [3: .fixed(shapes), 4: .fixed(20), 7: .glide(values: [0, 127], everyBeats: 1), 12: .fixed(rainbow)]),
        // The shape large on every beat and small in between, while it turns once in two bars.
        LaserLook(
            id: starterID(9), name: "Shape pulse", gate: .always,
            controls: [
                3: .fixed(shapes), 4: .fixed(20), 5: .glide(values: [110, 30], everyBeats: 0.5),
                6: .loop(values: turn, everyBeats: 8), 12: .fixed(rainbow),
            ]),
    ]

    /// The starter looks added after the first four (`starters` 5…): a file saved before they existed
    /// gets them once (see `LaserSettings.upgradeStarters`).
    public static let addedStarters: [LaserLook] = Array(starters.dropFirst(4))

    /// The starter looks as earlier versions wrote them into `laser.json`. A saved look that still
    /// equals one of these was never edited and is replaced by today's look of the same id.
    /// - The first ones were guessed from the manual before a real unit was seen: all of their patterns
    ///   turned out to be one cartoon (the dolphin).
    /// - The second ones drew shapes but left turning, zooming and running to the unit's own movement
    ///   (values above 127), which the real unit does not have: those looks stood still.
    public static let earlierStarters: [LaserLook] = [
        LaserLook(id: starterID(1), name: "Calm", gate: .followScene, controls: [4: .fixed(2), 6: .fixed(196), 12: .sceneColor]),
        LaserLook(
            id: starterID(2), name: "Groove", gate: .followScene,
            controls: [4: .steps(values: [2, 6, 10, 14], everyBeats: 4), 6: .energy(low: 192, high: 223), 12: .sceneColor]),
        earlierDrop(everyBeats: 1),
        earlierDrop(everyBeats: 4),
        LaserLook(
            id: starterID(1), name: "Calm", gate: .followScene,
            controls: [3: .fixed(shapes), 4: .fixed(20), 6: .fixed(196), 12: .sceneColor]),
        LaserLook(
            id: starterID(2), name: "Groove", gate: .followScene,
            controls: [
                3: .fixed(shapes), 4: .steps(values: [20, 35], everyBeats: 4), 6: .energy(low: 192, high: 223), 12: .sceneColor,
            ]),
        LaserLook(
            id: starterID(3), name: "Drop", gate: .always,
            controls: [
                3: .fixed(shapes), 4: .fixed(20), 6: .energy(low: 204, high: 223), 7: .glide(values: [0, 127], everyBeats: 2),
                12: .fixed(rainbow),
            ]),
        LaserLook(
            id: starterID(6), name: "Dots run", gate: .always,
            controls: [3: .fixed(shapes), 4: .fixed(35), 7: .energy(low: 232, high: 255), 12: .fixed(rainbow)]),
        LaserLook(
            id: starterID(7), name: "Shape spin", gate: .always,
            controls: [3: .fixed(shapes), 4: .fixed(20), 6: .energy(low: 204, high: 223), 12: .fixed(rainbow)]),
        LaserLook(
            id: starterID(9), name: "Shape pulse", gate: .always,
            controls: [
                3: .fixed(shapes), 4: .fixed(20), 5: .energy(low: 200, high: 223), 6: .fixed(196), 12: .fixed(rainbow),
            ]),
    ]

    private static func earlierDrop(everyBeats: Double) -> LaserLook {
        LaserLook(
            id: starterID(3), name: "Drop", gate: .always,
            controls: [
                4: .steps(values: [1, 5, 9, 13, 17, 21, 25, 29], everyBeats: everyBeats),
                5: .energy(low: 192, high: 223),
                6: .energy(low: 224, high: 255),
                12: .fixed(176),
            ])
    }

    /// CH6 of the L2600 from one end of its angles to the other: one full turn.
    private static let turn: [UInt8] = [0, 127]
    /// CH3 of the L2600: the Shapes library (0 is the cartoon animations).
    private static let shapes: UInt8 = 240
    /// CH12 of the L2600: seven colours across the pattern.
    private static let rainbow: UInt8 = 176

    private static func starterID(_ n: Int) -> UUID {
        UUID(uuidString: String(format: "1A5E0000-0000-4000-8000-%012ld", n)) ?? UUID()
    }

    // MARK: Codable

    private enum CodingKeys: String, CodingKey { case id, name, gate, controls }

    private struct ChannelKey: CodingKey {
        var stringValue: String
        var intValue: Int? { Int(stringValue) }
        init(stringValue: String) { self.stringValue = stringValue }
        init(intValue: Int) { stringValue = String(intValue) }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        gate = ((try? c.decodeIfPresent(String.self, forKey: .gate)) ?? nil).flatMap(LaserGate.init(rawValue:)) ?? .followScene
        var controls: [Int: ControlSetting] = [:]
        if let entries = try? c.nestedContainer(keyedBy: ChannelKey.self, forKey: .controls) {
            for key in entries.allKeys {
                guard let channel = Int(key.stringValue), (1...512).contains(channel),
                    let setting = try? entries.decode(ControlSetting.self, forKey: key)
                else { continue }
                controls[channel] = setting
            }
        }
        self.controls = controls
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(gate, forKey: .gate)
        var entries = c.nestedContainer(keyedBy: ChannelKey.self, forKey: .controls)
        for channel in controls.keys.sorted() {
            if let setting = controls[channel] { try entries.encode(setting, forKey: ChannelKey(intValue: channel)) }
        }
    }
}

// MARK: - Preview decode

/// What one layer of a laser is doing, read back from its control bytes, for the stand-in drawing on
/// the stage and the readout in words. An approximation of the unit, not a simulation.
public struct LaserLayerState: Equatable, Sendable {
    public var on: Bool
    /// Pattern group: 1… as the unit numbers them, 0 for its "group 0" and for a layer without a group channel.
    public var group: Int
    /// The pattern channel's byte.
    public var pattern: Int
    /// nil = multicolour (the pattern's original colours or a colour effect).
    public var color: LightColor?
    /// 0…1. 0.5 while the size is animated and for a layer without a zoom channel.
    public var size: Double
    /// 0 static, 0…1 animated.
    public var sizeSpeed: Double
    /// 0…1 static rotation (fraction of the channel's static range).
    public var angle: Double
    /// −1…1; positive = clockwise.
    public var spin: Double
    /// Static offset from the home position, inside −1…1; positive x = right, positive y = up. The L2600
    /// convention fills 0…1 only: channel value 0 is taken as home and 127 as the full offset. Which way
    /// the unit really moves, and whether its home is at 0 or in the middle, is not in the manual.
    public var x: Double
    public var y: Double
    /// −1…1 animated movement; positive x = right, positive y = up.
    public var driftX: Double
    public var driftY: Double

    public init(
        on: Bool, group: Int, pattern: Int, color: LightColor?, size: Double, sizeSpeed: Double, angle: Double, spin: Double,
        x: Double, y: Double, driftX: Double, driftY: Double
    ) {
        self.on = on; self.group = group; self.pattern = pattern; self.color = color
        self.size = size; self.sizeSpeed = sizeSpeed; self.angle = angle; self.spin = spin
        self.x = x; self.y = y; self.driftX = driftX; self.driftY = driftY
    }
}

extension LaserMap {
    /// One state per layer from a fixture's composed bytes (`bytes[0]` = channel 1). Channels beyond the
    /// bytes, or outside 1…, read as absent. The conventions are the ones of the Ehaho L2600 manual:
    ///
    /// - **Power**: 0 = off, 1…254 = on. 255 on the first layer is off ("Pattern A, OFF"); 255 on a later
    ///   layer shows that layer alone ("Group A OFF, Group B ON"), so it also switches the first one off.
    /// - **Group**: sixteen values per group, 0–15 = group 1 … 208–223 = group 14, 224–255 = group 0.
    /// - **Colour**: the profile's table; an option covers the values from its own up to the next option
    ///   (the last one is as wide as the one before). Below the first option and above the last: nil.
    /// - **Zoom, rotation, move**: 0–127 is a static value (`size`, `angle`, `x`, `y` = value / 127), 128–255
    ///   is animated in four bands of 32 (128–159, 160–191, 192–223, 224–255) whose speed rises inside
    ///   each band, from 1/32 to 1. While a channel is animated its static field rests (0.5 for `size`, else 0).
    ///   - Zoom bands (zoom out, zoom in, in/out, zoom with rotation) all become `sizeSpeed`; `size` is 0.5.
    ///   - Rotation: 192–223 clockwise → `spin` > 0; 224–255 counter-clockwise → `spin` < 0. The two
    ///     swinging bands cannot be told apart by a sign: 128–159 (two turns each way) is drawn as a
    ///     clockwise spin, 160–191 (one turn each way) as a clockwise spin at half speed.
    ///   - Move X: 128–159 wave up → `driftY` > 0; 160–191 wave down → `driftY` < 0; 192–223 left →
    ///     `driftX` < 0; 224–255 right → `driftX` > 0.
    ///   - Move Y: 128–159 wave right → `driftX` > 0; 160–191 wave left → `driftX` < 0; 192–223 down →
    ///     `driftY` < 0; 224–255 up → `driftY` > 0.
    ///   The drifts of both channels add up, clamped to −1…1.
    public func states(bytes: [UInt8]) -> [LaserLayerState] {
        func byte(_ channel: Int?) -> UInt8? {
            guard let channel, channel >= 1, channel <= bytes.count else { return nil }
            return bytes[channel - 1]
        }
        var soloLater = false
        for layer in layers.dropFirst() where byte(layer.power) == 255 { soloLater = true }

        return layers.enumerated().map { index, layer in
            let power = byte(layer.power) ?? 0
            let on: Bool
            if index == 0 {
                on = power >= 1 && power <= 254 && !soloLater
            } else {
                on = power >= 1
            }
            let group = byte(layer.group).map { $0 >= 224 ? 0 : Int($0) / 16 + 1 } ?? 0
            let pattern = Int(byte(layer.pattern) ?? 0)
            let color = byte(layer.color).flatMap(fixedColor)

            var size = 0.5, sizeSpeed = 0.0
            if let zoom = byte(layer.zoom) {
                if let moving = Self.dynamic(zoom) { sizeSpeed = moving.speed } else { size = Double(zoom) / 127 }
            }

            var angle = 0.0, spin = 0.0
            if let rotation = byte(layer.rotation) {
                if let moving = Self.dynamic(rotation) {
                    switch moving.band {
                    case 1: spin = moving.speed * 0.5
                    case 3: spin = -moving.speed
                    default: spin = moving.speed
                    }
                } else {
                    angle = Double(rotation) / 127
                }
            }

            var x = 0.0, y = 0.0, driftX = 0.0, driftY = 0.0
            if let moveX = byte(layer.moveX) {
                if let moving = Self.dynamic(moveX) {
                    switch moving.band {
                    case 0: driftY += moving.speed
                    case 1: driftY -= moving.speed
                    case 2: driftX -= moving.speed
                    default: driftX += moving.speed
                    }
                } else {
                    x = Double(moveX) / 127
                }
            }
            if let moveY = byte(layer.moveY) {
                if let moving = Self.dynamic(moveY) {
                    switch moving.band {
                    case 0: driftX += moving.speed
                    case 1: driftX -= moving.speed
                    case 2: driftY -= moving.speed
                    default: driftY += moving.speed
                    }
                } else {
                    y = Double(moveY) / 127
                }
            }
            return LaserLayerState(
                on: on, group: group, pattern: pattern, color: color, size: size, sizeSpeed: sizeSpeed, angle: angle, spin: spin,
                x: x, y: y, driftX: min(1, max(-1, driftX)), driftY: min(1, max(-1, driftY)))
        }
    }

    /// Band 0…3 and speed 1/32…1 of an animated value (128…255); nil for a static one.
    private static func dynamic(_ value: UInt8) -> (band: Int, speed: Double)? {
        guard value >= 128 else { return nil }
        let offset = Int(value) - 128
        return (offset / 32, Double(offset % 32 + 1) / 32)
    }

    /// The fixed colour a colour-channel byte selects, nil for the original colours and colour effects.
    private func fixedColor(_ value: UInt8) -> LightColor? {
        var best: LaserColorOption?
        var hasNext = false
        for option in colors {
            if option.value > value {
                hasNext = true
            } else if best.map({ option.value > $0.value }) ?? true {
                best = option
            }
        }
        guard let best else { return nil }
        if !hasNext {
            var previous = 0
            for option in colors where option.value < best.value { previous = max(previous, Int(option.value)) }
            let width = max(1, Int(best.value) - previous)
            guard Int(value) < Int(best.value) + width else { return nil }
        }
        return LightColor(best.r, best.g, best.b)
    }
}
