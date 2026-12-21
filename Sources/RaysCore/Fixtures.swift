import Foundation
import RaysOutput

/// Meaning of one DMX channel of a fixture profile.
public enum ChannelKind: String, Codable, CaseIterable, Sendable {
    case dimmer, red, green, blue, white, blinder, amber, constant, ignore
    /// A channel RAYS does not compute from the scene's light (a laser's pattern, zoom, rotation…): its
    /// byte comes from the fixture's control values (a `LaserLook`), or `value` when there are none.
    case control

    public var label: String {
        switch self {
        case .dimmer: return "Dimmer"
        case .red: return String(localized: "Red")
        case .green: return String(localized: "Green")
        case .blue: return String(localized: "Blue")
        case .white: return String(localized: "White")
        case .blinder: return String(localized: "Independent white blinder")
        case .amber: return String(localized: "Amber")
        case .constant: return String(localized: "Fixed value")
        case .ignore: return String(localized: "Unused (0)")
        case .control: return String(localized: "Control")
        }
    }
}

/// A span of values of one channel and what it does ("192–223: Clockwise, slow to fast"), for the labels
/// of the laser bench. Never read when composing DMX.
public struct ChannelRange: Codable, Hashable, Sendable {
    public var from: UInt8
    public var to: UInt8
    public var label: String

    public init(from: UInt8, to: UInt8, label: String) {
        self.from = from
        self.to = to
        self.label = label
    }
}

/// One DMX channel of a fixture profile.
///
/// `name`, `ranges` and `gate` are optional and omitted from JSON when nil (synthesized `Codable`), so
/// profiles written before they existed encode exactly as before and their patch fingerprints stay identical.
public struct ChannelDefinition: Codable, Hashable, Sendable {
    public var kind: ChannelKind
    /// The byte of a `.constant` channel (e.g. shutter open) and the default byte of a `.control` channel.
    /// Everything else is computed.
    public var value: UInt8
    /// Optional explicit pixel/COB index. When nil (the default, omitted from JSON so existing
    /// fingerprints stay identical) the index is the channel's occurrence order for its kind:
    /// the 2nd red channel belongs to RGB segment 1, the 3rd blinder channel is COB 2.
    public var segment: Int?
    /// What the channel does ("Rotation"), for the laser bench. A label only.
    public var name: String?
    /// What each span of values does, for the laser bench. Labels only.
    public var ranges: [ChannelRange]?
    /// true for a `.control` channel that switches the fixture's output on and off: it is forced to 0
    /// whenever the fixture is dark (output scale 0, laser look not lit).
    public var gate: Bool?

    public init(
        _ kind: ChannelKind, value: UInt8 = 0, segment: Int? = nil, name: String? = nil, ranges: [ChannelRange]? = nil,
        gate: Bool? = nil
    ) {
        self.kind = kind
        self.value = value
        self.segment = segment
        self.name = name
        self.ranges = ranges
        self.gate = gate
    }
}

/// One library of patterns of a laser's layer, chosen by its group channel: what the group channel
/// sends to choose it, what the library is called and how many patterns it holds.
public struct LaserPatternSet: Codable, Hashable, Sendable {
    /// The value of the group channel that chooses this set. A set covers the group values from its
    /// own up to the one before the next set's.
    public var value: UInt8
    /// "Animations", "Shapes".
    public var name: String
    /// How many values of the pattern channel show a pattern of this set, counted from 0; nil for all 256.
    public var patterns: Int?

    public init(value: UInt8, name: String, patterns: Int? = nil) {
        self.value = value; self.name = name; self.patterns = patterns
    }

    /// The highest pattern value of the set: `patterns` − 1, kept inside 0…255.
    public var lastPattern: UInt8 { UInt8(min(255, max(0, (patterns ?? 256) - 1))) }
}

/// The channels of one layer of a laser, as 1-based channel numbers of the profile.
public struct LaserLayerMap: Codable, Hashable, Sendable {
    public var power: Int
    public var group: Int?
    public var pattern: Int
    public var zoom: Int?
    public var rotation: Int?
    public var moveX: Int?
    public var moveY: Int?
    public var color: Int?
    /// The pattern libraries the group channel switches between, as found on the real unit; nil when
    /// the profile does not say. What a pattern value shows depends on the set it is in.
    public var sets: [LaserPatternSet]?

    public init(
        power: Int, group: Int? = nil, pattern: Int, zoom: Int? = nil, rotation: Int? = nil, moveX: Int? = nil,
        moveY: Int? = nil, color: Int? = nil, sets: [LaserPatternSet]? = nil
    ) {
        self.power = power; self.group = group; self.pattern = pattern; self.zoom = zoom
        self.rotation = rotation; self.moveX = moveX; self.moveY = moveY; self.color = color
        self.sets = sets
    }

    /// The sets in ascending order of their value; empty without a group channel or without any.
    public var patternSets: [LaserPatternSet] {
        guard group != nil else { return [] }
        return (sets ?? []).sorted { $0.value < $1.value }
    }

    /// The set a value of the group channel chooses: the one with the highest value at or under it
    /// (the first set for a value under every set's); nil without sets.
    public func patternSet(group value: UInt8) -> LaserPatternSet? {
        let list = patternSets
        return list.last { $0.value <= value } ?? list.first
    }
}

/// One fixed colour of a laser's colour channel: the value that selects it and how it looks.
public struct LaserColorOption: Codable, Hashable, Sendable {
    public var value: UInt8
    public var name: String
    public var r: Double
    public var g: Double
    public var b: Double

    public init(value: UInt8, name: String, r: Double, g: Double, b: Double) {
        self.value = value; self.name = name; self.r = r; self.g = g; self.b = b
    }
}

/// Which channels of a laser profile mean what (the optional `"laser"` key): one entry per layer plus
/// the table of fixed colours. Used to follow the scene's colour (`ControlSetting.sceneColor`) and to
/// draw a stand-in on the stage (`states(bytes:)`). Never changes a DMX value by itself.
public struct LaserMap: Codable, Hashable, Sendable {
    public var layers: [LaserLayerMap]
    public var colors: [LaserColorOption]

    public init(layers: [LaserLayerMap], colors: [LaserColorOption]) {
        self.layers = layers
        self.colors = colors
    }
}

/// Where a fixture stands in the choreography. Not part of the confirmation fingerprint:
/// changing a role never changes which DMX channel means what.
public enum FixtureRole: String, Codable, CaseIterable, Identifiable, Sendable {
    case left, center, right
    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .left: return String(localized: "Left")
        case .center: return String(localized: "Center")
        case .right: return String(localized: "Right")
        }
    }
}

/// Extensible fixture description. Verified manufacturer profiles can be added as JSON files
/// in Application Support/RAYS/Profiles or via `ProfileLibrary.builtIn`.
public struct FixtureProfile: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var manufacturer: String
    public var mode: String
    public var isGeneric: Bool
    public var isVerified: Bool
    public var notes: String
    public var channels: [ChannelDefinition]
    /// Optional drawing appearance (`"visual"` key); nil = inferred from the channels, see `appearance`.
    /// Not part of the patch fingerprint: it never changes which DMX channel means what.
    public var visual: FixtureAppearance?
    /// Optional laser channel map (`"laser"` key), see `LaserMap`. Not part of the patch fingerprint.
    public var laser: LaserMap?

    public init(
        id: String, name: String, manufacturer: String = "Generico", mode: String = "", isGeneric: Bool = true,
        isVerified: Bool = false, notes: String = "", channels: [ChannelDefinition], visual: FixtureAppearance? = nil,
        laser: LaserMap? = nil
    ) {
        self.id = id; self.name = name; self.manufacturer = manufacturer; self.mode = mode
        self.isGeneric = isGeneric; self.isVerified = isVerified; self.notes = notes; self.channels = channels
        self.visual = visual
        self.laser = laser
    }

    /// Same required keys as before `visual` and `laser` existed; a malformed `visual` or `laser` is
    /// dropped instead of failing the profile (and a patch that embeds it).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        manufacturer = try c.decode(String.self, forKey: .manufacturer)
        mode = try c.decode(String.self, forKey: .mode)
        isGeneric = try c.decode(Bool.self, forKey: .isGeneric)
        isVerified = try c.decode(Bool.self, forKey: .isVerified)
        notes = try c.decode(String.self, forKey: .notes)
        channels = try c.decode([ChannelDefinition].self, forKey: .channels)
        visual = (try? c.decodeIfPresent(FixtureAppearance.self, forKey: .visual)) ?? nil
        laser = (try? c.decodeIfPresent(LaserMap.self, forKey: .laser)) ?? nil
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, manufacturer, mode, isGeneric, isVerified, notes, channels, visual, laser
    }

    public var footprint: Int { channels.count }

    /// true when some channel is a `.control`: the engine renders control bytes for this fixture.
    public var hasControls: Bool { channels.contains { $0.kind == .control } }

    public var problems: [String] {
        var p: [String] = []
        if channels.isEmpty { p.append(String(localized: "Profile “\(String(describing: name))” has no channels.")) }
        if channels.count > 512 { p.append(String(localized: "Profile “\(String(describing: name))” exceeds 512 channels.")) }
        let light: Set<ChannelKind> = [.dimmer, .red, .green, .blue, .white, .blinder, .amber, .control]
        if !channels.contains(where: { light.contains($0.kind) }) {
            p.append(String(localized: "Profile “\(String(describing: name))” has no light channels."))
        }
        return p
    }

    public var displayName: String { mode.isEmpty ? name : "\(name) · \(mode)" }

    /// Segment index of every channel (nil for channels that are not RGB or white/COB).
    public var channelSegments: [Int?] {
        var counters: [ChannelKind: Int] = [:]
        return channels.map { ch in
            let group: ChannelKind
            switch ch.kind {
            case .red, .green, .blue, .amber: group = ch.kind
            case .white, .blinder: group = .blinder
            default: return nil
            }
            let implicit = counters[group, default: 0]
            counters[group] = implicit + 1
            return min(63, max(0, ch.segment ?? implicit))
        }
    }

    /// Independent RGB pixel groups (TRI 380 25CH: 6; TRI 180 8CH: 1; none: 0).
    public var rgbSegmentCount: Int {
        let colorKinds: Set<ChannelKind> = [.red, .green, .blue, .amber]
        return zip(channels, channelSegments).filter { colorKinds.contains($0.0.kind) }
            .compactMap(\.1).max().map { $0 + 1 } ?? 0
    }

    /// Independent white/COB emitters (TRI 380 25CH: 3; TRI 180 8CH: 1; none: 0).
    public var cobCount: Int {
        zip(channels, channelSegments).filter { $0.0.kind == .white || $0.0.kind == .blinder }
            .compactMap(\.1).max().map { $0 + 1 } ?? 0
    }
}

/// Built-in fixture profiles plus the ones loaded from JSON files.
public struct ProfileLibrary: Sendable {
    public static let builtIn: [FixtureProfile] =
        [
            FixtureProfile(
                id: "generic.rgb3", name: "Generico RGB", mode: "3 canali",
                notes: "R, G, B", channels: [.init(.red), .init(.green), .init(.blue)]),
            FixtureProfile(
                id: "generic.rgbw4", name: "Generico RGBW", mode: "4 canali",
                notes: "R, G, B, W", channels: [.init(.red), .init(.green), .init(.blue), .init(.white)]),
            FixtureProfile(
                id: "generic.drgb4", name: "Generico Dimmer+RGB", mode: "4 canali",
                notes: "Dimmer, R, G, B", channels: [.init(.dimmer), .init(.red), .init(.green), .init(.blue)]),
            FixtureProfile(
                id: "generic.drgbw5", name: "Generico Dimmer+RGBW", mode: "5 canali",
                notes: "Dimmer, R, G, B, W",
                channels: [.init(.dimmer), .init(.red), .init(.green), .init(.blue), .init(.white)]),
        ] + VarytecRig.profiles

    public private(set) var profiles: [FixtureProfile]

    public init(extra: [FixtureProfile] = []) {
        var seen = Set<String>()
        profiles = (Self.builtIn + extra).filter { seen.insert($0.id).inserted }
    }

    public func profile(id: String) -> FixtureProfile? { profiles.first { $0.id == id } }

    /// Order for profile pickers: verified profiles, then built-in and generic ones, then the
    /// community/OFL profiles by manufacturer, name and footprint.
    public var pickerOrder: [FixtureProfile] {
        let builtIn = Set(Self.builtIn.map(\.id))
        let rest = profiles.filter { !$0.isVerified }
        let first = rest.filter { builtIn.contains($0.id) || $0.isGeneric }
        let others = rest.filter { !builtIn.contains($0.id) && !$0.isGeneric }.sorted {
            ($0.manufacturer.lowercased(), $0.name.lowercased(), $0.footprint) < (
                $1.manufacturer.lowercased(), $1.name.lowercased(), $1.footprint
            )
        }
        return profiles.filter(\.isVerified) + first + others
    }

    public func adding(_ more: [FixtureProfile]) -> ProfileLibrary {
        ProfileLibrary(extra: Array(profiles.dropFirst(Self.builtIn.count)) + more)
    }

    /// Loads every `*.json` FixtureProfile in `directory` and its subfolders (e.g. one folder per
    /// manufacturer), in path order; invalid files are reported, not fatal.
    public static func loadProfiles(in directory: URL) -> (profiles: [FixtureProfile], errors: [String]) {
        let base = directory.standardizedFileURL.path
        guard
            let enumerator = FileManager.default.enumerator(
                at: directory, includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles])
        else {
            return ([], [])
        }
        let files = enumerator.compactMap { $0 as? URL }
            .filter { $0.pathExtension.lowercased() == "json" }
            .sorted { $0.path < $1.path }
        var result: [FixtureProfile] = []
        var errors: [String] = []
        for file in files {
            let path = file.standardizedFileURL.path
            let relative = path.hasPrefix(base + "/") ? String(path.dropFirst(base.count + 1)) : file.lastPathComponent
            do {
                let data = try Data(contentsOf: file)
                if let list = try? JSONDecoder().decode([FixtureProfile].self, from: data) {
                    result += list
                } else {
                    result.append(try JSONDecoder().decode(FixtureProfile.self, from: data))
                }
            } catch {
                errors.append("\(relative): \(error.localizedDescription)")
            }
        }
        return (result, errors)
    }
}

// MARK: - Patch

/// A fixture placed in the patch: profile, universe, start address and stage role.
public struct PatchedFixture: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var label: String
    public var profileID: String
    /// Zero-based Art-Net Port-Address. The tested ODE sends wire universe 1 on both physical outputs.
    public var universe: Int
    /// DMX start address 1...512.
    public var address: Int
    /// Stage position for the choreography; nil = automatic (see `Patch.roles`).
    public var role: FixtureRole?
    /// Rig group (ADR 0005); nil = the classic group of `role`. Not read by the renderer yet.
    public var group: RigGroupID?
    /// Position inside the group on the stage canvas; nil = automatic. Layout data only: it moves the
    /// drawing of this one fixture (`PatchRig.fixturePositions`, `StageLayout`), never how scenes reach
    /// its group.
    public var offset: StagePoint?

    public init(
        id: UUID = UUID(), label: String, profileID: String, universe: Int, address: Int, role: FixtureRole? = nil,
        group: RigGroupID? = nil, offset: StagePoint? = nil
    ) {
        self.id = id; self.label = label; self.profileID = profileID; self.universe = universe; self.address = address
        self.role = role; self.group = group; self.offset = offset
    }

    /// The keys saved before groups existed decode exactly as before; a malformed `group` or `offset`
    /// is dropped instead of failing the patch.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        label = try c.decode(String.self, forKey: .label)
        profileID = try c.decode(String.self, forKey: .profileID)
        universe = try c.decode(Int.self, forKey: .universe)
        address = try c.decode(Int.self, forKey: .address)
        role = try c.decodeIfPresent(FixtureRole.self, forKey: .role)
        group = (try? c.decodeIfPresent(RigGroupID.self, forKey: .group)) ?? nil
        offset = (try? c.decodeIfPresent(StagePoint.self, forKey: .offset)) ?? nil
    }

    private enum CodingKeys: String, CodingKey { case id, label, profileID, universe, address, role, group, offset }
}

/// A problem that prevents a patch from being sent (overlap, missing profile…).
public struct PatchIssue: Equatable, Sendable, CustomStringConvertible {
    public var message: String
    public var description: String { message }
}

/// The user's rig: patched fixtures, custom profiles and the confirmed fingerprint. Persisted as patch.json.
public struct Patch: Codable, Equatable, Sendable {
    public var fixtures: [PatchedFixture]
    public var customProfiles: [FixtureProfile]
    /// Fingerprint of the patch the user confirmed on the real lights. Any edit invalidates it.
    public var confirmedFingerprint: String?
    /// Rig groups (ADR 0005); nil = `RigLayout.classic`, see `resolvedLayout`. Not read by the renderer yet.
    public var layout: RigLayout?

    public init(
        fixtures: [PatchedFixture] = [], customProfiles: [FixtureProfile] = [], confirmedFingerprint: String? = nil,
        layout: RigLayout? = nil
    ) {
        self.fixtures = fixtures; self.customProfiles = customProfiles; self.confirmedFingerprint = confirmedFingerprint
        self.layout = layout
    }

    /// The keys saved before layouts existed decode exactly as before; a malformed `layout` is dropped
    /// (the classic layout is used) instead of failing the patch.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        fixtures = try c.decode([PatchedFixture].self, forKey: .fixtures)
        customProfiles = try c.decode([FixtureProfile].self, forKey: .customProfiles)
        confirmedFingerprint = try c.decodeIfPresent(String.self, forKey: .confirmedFingerprint)
        layout = (try? c.decodeIfPresent(RigLayout.self, forKey: .layout)) ?? nil
    }

    private enum CodingKeys: String, CodingKey { case fixtures, customProfiles, confirmedFingerprint, layout }

    public static let empty = Patch()

    public func library(base: ProfileLibrary) -> ProfileLibrary { base.adding(customProfiles) }

    /// Stable FNV-1a hash of fixtures + the profiles they use (channel maps included).
    public func fingerprint(library base: ProfileLibrary) -> String {
        let lib = library(base: base)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        // Same keys as PatchedFixture minus `role`, `group` and `offset`, so fingerprints confirmed before roles existed stay valid.
        struct CanonFixture: Encodable { var id: UUID; var label: String; var profileID: String; var universe: Int; var address: Int }
        struct Canon: Encodable { var fixtures: [CanonFixture]; var profiles: [FixtureProfile?] }
        let canon = Canon(
            fixtures: fixtures.map {
                CanonFixture(
                    id: $0.id, label: $0.label, profileID: $0.profileID,
                    universe: $0.universe, address: $0.address)
            },
            // Without `visual` and `laser`: drawing data never changes which DMX channel means what.
            profiles: fixtures.map { lib.profile(id: $0.profileID)?.fingerprinted })
        let data = (try? encoder.encode(canon)) ?? Data()
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in data { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 }
        return String(format: "%016llx", hash)
    }

    public func isConfirmed(library: ProfileLibrary) -> Bool {
        confirmedFingerprint != nil && confirmedFingerprint == fingerprint(library: library)
    }

    public mutating func setConfirmed(_ confirmed: Bool, library: ProfileLibrary) {
        confirmedFingerprint = confirmed ? fingerprint(library: library) : nil
    }

    /// Choreography role of every fixture. Explicit roles win. Otherwise a fixture with six or
    /// more RGB segments (TRI 380) is the centre, a lone fixture is the left side light, and the
    /// rest follow their position in the list (first third left, middle centre, last third right).
    public func roles(library base: ProfileLibrary) -> [FixtureRole] {
        let lib = library(base: base)
        let n = fixtures.count
        return fixtures.enumerated().map { i, f in
            if let role = f.role { return role }
            if let p = lib.profile(id: f.profileID), p.rgbSegmentCount >= 6 { return .center }
            guard n > 1 else { return .left }
            let x = Double(i) / Double(n - 1)
            return x < 0.34 ? .left : (x > 0.66 ? .right : .center)
        }
    }

    public var universes: [PortAddress] {
        Array(Set(fixtures.compactMap { PortAddress($0.universe) })).sorted()
    }

    public func validate(library base: ProfileLibrary, allowedUniverses: ClosedRange<Int> = 0...1) -> [PatchIssue] {
        let lib = library(base: base)
        var issues: [PatchIssue] = []
        var ranges: [(fixture: PatchedFixture, range: ClosedRange<Int>)] = []
        for profile in customProfiles { issues += profile.problems.map(PatchIssue.init) }
        for f in fixtures {
            guard let profile = lib.profile(id: f.profileID) else {
                issues.append(
                    PatchIssue(
                        message: String(
                            localized:
                                "\(String(describing: f.label)): unknown profile “\(String(describing: f.profileID))”. No data will be sent."
                        )))
                continue
            }
            if !allowedUniverses.contains(f.universe) {
                issues.append(
                    PatchIssue(
                        message:
                            String(
                                localized:
                                    "\(String(describing: f.label)): universe \(String(describing: f.universe)) is not available (allowed \(String(describing: allowedUniverses.lowerBound))–\(String(describing: allowedUniverses.upperBound)))."
                            )
                    ))
            }
            guard (1...512).contains(f.address) else {
                issues.append(
                    PatchIssue(
                        message: String(
                            localized: "\(String(describing: f.label)): address \(String(describing: f.address)) is outside 1–512.")))
                continue
            }
            let end = f.address + profile.footprint - 1
            if profile.footprint < 1 || end > 512 {
                issues.append(
                    PatchIssue(
                        message: String(
                            localized:
                                "\(String(describing: f.label)): channels \(String(describing: f.address))–\(String(describing: end)) go past the 512 limit."
                        )))
                continue
            }
            let range = f.address...end
            for other in ranges where other.fixture.universe == f.universe && other.range.overlaps(range) {
                issues.append(
                    PatchIssue(
                        message:
                            String(
                                localized:
                                    "\(String(describing: f.label)) (\(String(describing: range.lowerBound))–\(String(describing: range.upperBound))) overlaps \(String(describing: other.fixture.label)) (\(String(describing: other.range.lowerBound))–\(String(describing: other.range.upperBound))) in universe \(String(describing: f.universe))."
                            )
                    ))
            }
            ranges.append((f, range))
        }
        return issues
    }

    /// Adds `count` fixtures at consecutive addresses starting at `startAddress`.
    public mutating func addGroup(profile: FixtureProfile, count: Int, startAddress: Int, universe: Int) {
        let base = fixtures.count
        for i in 0..<max(0, count) {
            fixtures.append(
                PatchedFixture(
                    label: "Luce \(base + i + 1)", profileID: profile.id, universe: universe,
                    address: startAddress + i * profile.footprint))
        }
    }
}
