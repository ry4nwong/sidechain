import Foundation
import RaysCore

/// A pad as the laser looks are assigned to it: a slot of a scene bank.
public struct LaserPad: Equatable, Hashable, Sendable {
    public var bank: SceneBank
    public var slot: SceneID

    public init(bank: SceneBank, slot: SceneID) {
        self.bank = bank
        self.slot = slot
    }
}

/// The user's laser looks and which pad plays which one. Stored in `laser.json` next to `show.json`.
///
/// JSON: `{"looks": [ … ], "assignments": {"house/aurora": "<look id>", …}, "defaultLook": "<look id>"}`.
/// The key of an assignment is `"<bank id>/<SceneID raw value>"` (see `key(bank:slot:)`).
///
/// Rules, kept by `sanitized` (decoding and every mutator here go through it):
/// - There is always at least one look: an empty list becomes `LaserLook.starters` again, so a patched
///   laser never runs without a look.
/// - `defaultLook` always names one of `looks` (the first one when it did not).
/// - An assignment to a look that does not exist is kept in the file but ignored when a pad starts.
///
/// Decoding is tolerant: a missing key takes its default (a missing file or `{}` gives the starter looks
/// with Calm as default and the pads of the built-in banks as `starterAssignments` says), a look or
/// assignment that does not decode is skipped, and unknown keys are ignored. Only a file that is not an object, or
/// whose `looks`/`assignments` have the wrong JSON type, fails to decode; `ConfigStore` then keeps it aside.
public struct LaserSettings: Codable, Equatable, Sendable {
    public static let maxNameLength = 40

    public var looks: [LaserLook]
    /// Pad key (`key(bank:slot:)`) → look id.
    public var assignments: [String: UUID]
    /// The look of every pad without an assignment, and of personal scenes.
    public var defaultLook: UUID?
    /// The user's names for what the channels of a laser show (`LaserNames`), by fixture profile id.
    /// Empty until some are given on the bench.
    public var names: [String: LaserNames]

    /// The starter looks, Calm as default, and the pads of the built-in banks as `starterAssignments` says.
    public init() {
        self.init(looks: LaserLook.starters, assignments: Self.starterAssignments, defaultLook: LaserLook.starters.first?.id)
    }

    public init(looks: [LaserLook], assignments: [String: UUID], defaultLook: UUID?, names: [String: LaserNames] = [:]) {
        self.looks = looks
        self.assignments = assignments
        self.defaultLook = defaultLook
        self.names = names
        self = sanitized
    }

    /// The names given to the channels of the laser with this profile; empty without any.
    public func names(profile id: String) -> LaserNames { names[id] ?? LaserNames() }

    /// Replaces the names of one profile. No names at all removes the profile's entry.
    public mutating func setNames(_ next: LaserNames, profile id: String) {
        guard !id.isEmpty else { return }
        let clean = next.sanitized
        names[id] = clean.isEmpty ? nil : clean
    }

    /// House: Build (`aurora`) → Groove and Drop (`respiro`) → Drop. The EDM bank (`club`) keeps the
    /// laser for its drops: Breakdown and Build → Off, Drop → Drop, and Drop 2 (`chase`) → Drop too:
    /// that scene keeps the lights low for the laser, so its look is the one that is always on.
    static let starterAssignments: [String: UUID] = {
        let starters = LaserLook.starters
        var map: [String: UUID] = [:]
        guard starters.count >= 4 else { return map }
        map[key(bank: .house, slot: .aurora)] = starters[1].id
        map[key(bank: .house, slot: .respiro)] = starters[2].id
        map[key(bank: .club, slot: .ambra)] = starters[3].id
        map[key(bank: .club, slot: .aurora)] = starters[3].id
        map[key(bank: .club, slot: .respiro)] = starters[2].id
        map[key(bank: .club, slot: .chase)] = starters[2].id
        return map
    }()

    // MARK: Lookup

    /// `"<bank id>/<SceneID raw value>"`, e.g. `"house/aurora"`.
    public static func key(bank: SceneBank, slot: SceneID) -> String { "\(bank.rawValue)/\(slot.rawValue)" }

    public func look(id: UUID) -> LaserLook? { looks.first { $0.id == id } }

    /// The id of the look assigned to a pad, nil without an assignment or when that look is gone.
    public func assignedLookID(bank: SceneBank, slot: SceneID) -> UUID? {
        guard let id = assignments[Self.key(bank: bank, slot: slot)], look(id: id) != nil else { return nil }
        return id
    }

    /// The look a pad plays: its assignment, or the default look. Pass nil for a scene that is no pad
    /// (a personal scene): the default look.
    public func look(bank: SceneBank?, slot: SceneID?) -> LaserLook? {
        if let bank, let slot, let id = assignedLookID(bank: bank, slot: slot), let assigned = look(id: id) { return assigned }
        return defaultLook.flatMap(look(id:)) ?? looks.first
    }

    public func look(for pad: LaserPad?) -> LaserLook? { look(bank: pad?.bank, slot: pad?.slot) }

    // MARK: Editing

    /// Assigns a look to a pad; nil removes the assignment (the pad plays the default look). A look that
    /// does not exist is not assigned.
    public mutating func assign(_ id: UUID?, bank: SceneBank, slot: SceneID) {
        let key = Self.key(bank: bank, slot: slot)
        guard let id else {
            assignments[key] = nil
            return
        }
        guard look(id: id) != nil else { return }
        assignments[key] = id
    }

    /// Replaces the look with the same id or appends a new one. Returns the stored copy (clean name).
    @discardableResult
    public mutating func upsert(_ look: LaserLook) -> LaserLook {
        var clean = look
        clean.name = Self.cleanName(look.name)
        if let i = looks.firstIndex(where: { $0.id == clean.id }) { looks[i] = clean } else { looks.append(clean) }
        self = sanitized
        return clean
    }

    /// Makes an existing look the default. False for an unknown id.
    @discardableResult
    public mutating func setDefault(_ id: UUID) -> Bool {
        guard look(id: id) != nil else { return false }
        defaultLook = id
        return true
    }

    /// Deletes a look and every assignment to it. When it was the default look, the first remaining
    /// look becomes the default. The last look cannot be deleted (false), nor an unknown id.
    @discardableResult
    public mutating func delete(_ id: UUID) -> Bool {
        guard looks.count > 1, looks.contains(where: { $0.id == id }) else { return false }
        looks.removeAll { $0.id == id }
        assignments = assignments.filter { $0.value != id }
        if defaultLook == id { defaultLook = nil }
        self = sanitized
        return true
    }

    /// Trimmed single-line name, at most `maxNameLength` characters; "Look" when nothing is left.
    public static func cleanName(_ raw: String) -> String {
        let words = raw.split(whereSeparator: { $0.isWhitespace || $0.isNewline })
        let short = String(words.joined(separator: " ").prefix(maxNameLength)).trimmingCharacters(in: .whitespaces)
        return short.isEmpty ? String(localized: "Look") : short
    }

    /// The same settings with the rules of this type applied (see the type's description).
    public var sanitized: LaserSettings {
        var s = self
        var seen = Set<UUID>()
        s.looks = looks.filter { seen.insert($0.id).inserted }
        for i in s.looks.indices { s.looks[i].name = Self.cleanName(s.looks[i].name) }
        if s.looks.isEmpty { s.looks = LaserLook.starters }
        let known = s.defaultLook.map { id in s.looks.contains { $0.id == id } } ?? false
        if !known { s.defaultLook = s.looks.first?.id }
        s.names = [:]
        for (profile, list) in names where !profile.isEmpty {
            let clean = list.sanitized
            if !clean.isEmpty { s.names[profile] = clean }
        }
        return s
    }

    // MARK: Codable

    private enum CodingKeys: String, CodingKey { case looks, assignments, defaultLook, names }

    private struct PadKey: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    /// An array element that may fail to decode without failing the array.
    private struct Lossy<T: Decodable>: Decodable {
        var value: T?
        init(from decoder: Decoder) throws { value = try? T(from: decoder) }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        var looks = LaserLook.starters
        if c.contains(.looks) { looks = try c.decode([Lossy<LaserLook>].self, forKey: .looks).compactMap(\.value) }
        var assignments = Self.starterAssignments
        if c.contains(.assignments) {
            let entries = try c.nestedContainer(keyedBy: PadKey.self, forKey: .assignments)
            assignments = [:]
            for key in entries.allKeys where !key.stringValue.isEmpty {
                if let id = try? entries.decode(UUID.self, forKey: key) { assignments[key.stringValue] = id }
            }
        }
        let defaultLook = try? c.decodeIfPresent(UUID.self, forKey: .defaultLook)
        Self.addEDMStarters(looks: &looks, assignments: &assignments)
        // Names are an addition: a file without them, or with something else under the key, has none.
        var names: [String: LaserNames] = [:]
        if let entries = try? c.nestedContainer(keyedBy: PadKey.self, forKey: .names) {
            for key in entries.allKeys where !key.stringValue.isEmpty {
                if let list = try? entries.decode(LaserNames.self, forKey: key) { names[key.stringValue] = list }
            }
        }
        self.init(looks: looks, assignments: assignments, defaultLook: defaultLook, names: names)
    }

    /// A file saved while the Club bank still had six pads holds that bank's two starter assignments
    /// (Build on Groove, Drop on Drop) and no Off look. When those two are still exactly as they were
    /// and nothing else of the bank was assigned, it gets what a new installation gets for the EDM
    /// bank: the Off look, Breakdown and Build on it, and Drop 2 on Drop. Assignments the user made
    /// for that bank, and a file that already knows the Off look, are left alone.
    static func addEDMStarters(looks: inout [LaserLook], assignments: inout [String: UUID]) {
        let starters = LaserLook.starters
        guard starters.count >= 4 else { return }
        let groove = starters[1].id, drop = starters[2].id, off = starters[3]
        let club = assignments.filter { $0.key.hasPrefix(SceneBank.club.rawValue + "/") }
        let earlier = [key(bank: .club, slot: .aurora): groove, key(bank: .club, slot: .respiro): drop]
        guard club == earlier, !looks.contains(where: { $0.id == off.id }), looks.contains(where: { $0.id == drop }) else { return }
        looks.append(off)
        assignments[key(bank: .club, slot: .ambra)] = off.id
        assignments[key(bank: .club, slot: .aurora)] = off.id
        assignments[key(bank: .club, slot: .chase)] = drop
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(looks, forKey: .looks)
        var entries = c.nestedContainer(keyedBy: PadKey.self, forKey: .assignments)
        for key in assignments.keys.sorted() {
            if let id = assignments[key] { try entries.encode(id, forKey: PadKey(stringValue: key)) }
        }
        try c.encodeIfPresent(defaultLook, forKey: .defaultLook)
        // Only once there are some: a file of a user who never named anything stays as it was.
        if !names.isEmpty {
            var entries = c.nestedContainer(keyedBy: PadKey.self, forKey: .names)
            for key in names.keys.sorted() {
                if let list = names[key] { try entries.encode(list, forKey: PadKey(stringValue: key)) }
            }
        }
    }
}
