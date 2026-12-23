import Foundation

/// A panel of the Live window. The raw values are stored in the saved layout: never rename them.
public enum LivePanel: String, Codable, CaseIterable, Identifiable, Sendable {
    case tempo, stage, scenes, customScenes, performance
    /// The laser's look, its readout and the door to the laser bench. In no preset: it starts hidden and
    /// is added in Layout mode.
    case laser
    /// The track the lights follow, as a waveform: full width at the top of every preset. The window
    /// shows it only while rekordbox is the beat source (there is no track to draw otherwise).
    case track
    public var id: String { rawValue }

    /// The performance panel holds the output switch, Build → Drop, Flash and Stop, so it can never be hidden.
    /// Blackout itself lives in the top bar, outside the grid.
    public var canHide: Bool { self != .performance }

    /// Panels that take the free height of the window (the stage) instead of their natural height.
    public var fillsHeight: Bool { self == .stage }

    /// Panels the window no longer has. The user's own scenes are a tab of the Scenes panel now
    /// (`SceneTab.mine`), not a panel. The case stays, so a layout saved with it keeps decoding.
    public static let retired: Set<LivePanel> = [.customScenes]
}

/// One panel in the Live grid and how many of the 12 columns it spans.
public struct LivePanelSlot: Codable, Equatable, Sendable, Identifiable {
    public var panel: LivePanel
    public var span: Int
    public var id: LivePanel { panel }

    public init(_ panel: LivePanel, span: Int) {
        self.panel = panel
        self.span = LiveLayout.clampSpan(span)
    }
}

/// The user's arrangement of the Live window: an ordered list of panels on a 12-column grid.
/// Panels flow left to right and wrap to a new row when the next one does not fit.
///
/// Every row is full: its spans add up to 12. So wrapping the list always gives the same rows back, and
/// no panel moves to another row unless it is put there. Editing works on the rows (a panel is placed
/// beside, above or below another one; the edge between two panels of a row is moved) and writes the
/// list back.
///
/// Pure value type: the app edits it in Layout mode and saves it as JSON in the preferences.
/// Decoding is tolerant, so a layout saved by a newer or older Sidechain always opens.
public struct LiveLayout: Codable, Equatable, Sendable {
    public static let columns = 12
    /// The narrowest a panel can be, so a row holds four panels at most.
    public static let minSpan = 3
    public static let maxPanelsInRow = columns / minSpan
    /// Written with a saved layout. A layout saved without one is version 1, from before the Track
    /// panel existed: it gets that panel at the top, once. From version 2 on a layout without the
    /// panel is one whose user hid it.
    public static let currentVersion = 2

    public private(set) var slots: [LivePanelSlot]

    public init(_ slots: [LivePanelSlot]) {
        self.slots = Self.normalized(slots)
    }

    // MARK: Presets

    public enum Preset: String, CaseIterable, Identifiable, Sendable {
        case classic, tempoRight, bigStage, minimal
        public var id: String { rawValue }

        public var layout: LiveLayout {
            switch self {
            case .classic:
                return LiveLayout([
                    .init(.track, span: 12), .init(.tempo, span: 3), .init(.stage, span: 9), .init(.scenes, span: 12),
                    .init(.customScenes, span: 12), .init(.performance, span: 12),
                ])
            case .tempoRight:
                return LiveLayout([
                    .init(.track, span: 12), .init(.stage, span: 9), .init(.tempo, span: 3), .init(.scenes, span: 12),
                    .init(.customScenes, span: 12), .init(.performance, span: 12),
                ])
            case .bigStage:
                return LiveLayout([
                    .init(.track, span: 12), .init(.stage, span: 12), .init(.scenes, span: 12), .init(.customScenes, span: 12),
                    .init(.performance, span: 12),
                ])
            case .minimal:
                return LiveLayout([
                    .init(.track, span: 12), .init(.stage, span: 12), .init(.scenes, span: 12), .init(.performance, span: 12),
                ])
            }
        }
    }

    /// The arrangement Sidechain had before layouts were editable, with the Track panel above it.
    public static let standard = Preset.classic.layout

    /// This layout without `panels`, for a window that has nothing to show in them right now. The
    /// saved layout keeps them. Each one leaves its row as a hidden panel does, so the others stay in
    /// their rows.
    public func hiding(_ panels: Set<LivePanel>) -> LiveLayout {
        var rows = rows
        for panel in visiblePanels where panels.contains(panel) && panel.canHide { Self.take(panel, outOf: &rows) }
        return LiveLayout(rows.flatMap { $0 })
    }

    /// This layout as the window has it today: without the panels it no longer has
    /// (`LivePanel.retired`). Each one leaves its row as a hidden panel does, so the others stay in
    /// their rows. A saved layout and a preset both go through this before they are shown.
    public var current: LiveLayout {
        visiblePanels.contains(where: LivePanel.retired.contains) ? hiding(LivePanel.retired) : self
    }

    // MARK: Queries

    public var visiblePanels: [LivePanel] { slots.map(\.panel) }
    public var hiddenPanels: [LivePanel] { LivePanel.allCases.filter { !contains($0) } }
    /// The hidden panels Layout mode offers to put back: the hidden ones the window still has.
    public var offeredPanels: [LivePanel] { hiddenPanels.filter { !LivePanel.retired.contains($0) } }
    public func contains(_ panel: LivePanel) -> Bool { slots.contains { $0.panel == panel } }
    public func span(of panel: LivePanel) -> Int? { slots.first { $0.panel == panel }?.span }

    /// Slots grouped in rows, left to right, wrapping when the next panel does not fit in 12 columns.
    /// Every row is full, so these are the rows the layout was edited in.
    public var rows: [[LivePanelSlot]] { Self.wrapped(slots) }

    // MARK: Placing

    /// A side of a panel: beside it in its row, or a row of its own over or under its row.
    public enum Edge: Sendable, Equatable { case leading, trailing, above, below }

    /// Puts `panel` beside `target` (sharing its row) or in a row of its own above or below `target`'s
    /// row. Does nothing when `canPlace` is false.
    ///
    /// The panel leaves its row first (see `hide`). Beside the target it takes half of the target's
    /// columns, rounded down and three at least; a target too narrow for that keeps three, and the
    /// missing columns come from the widest other panels of the row.
    public mutating func place(_ panel: LivePanel, _ edge: Edge, of target: LivePanel) {
        guard let rows = placing(panel, edge, of: target) else { return }
        slots = Self.normalized(rows.flatMap { $0 })
    }

    /// False for a panel onto itself, for a hidden panel or target, for a side of a row that already
    /// holds four other panels, and for a move that would leave every panel where it is.
    public func canPlace(_ panel: LivePanel, _ edge: Edge, of target: LivePanel) -> Bool {
        placing(panel, edge, of: target) != nil
    }

    /// The rows after `place`, or nil where `canPlace` is false.
    private func placing(_ panel: LivePanel, _ edge: Edge, of target: LivePanel) -> [[LivePanelSlot]]? {
        guard panel != target, contains(panel), contains(target) else { return nil }
        let before = rows
        var rows = before
        Self.take(panel, outOf: &rows)
        guard let (row, column) = Self.position(of: target, in: rows) else { return nil }
        switch edge {
        case .leading, .trailing:
            guard rows[row].count < Self.maxPanelsInRow else { return nil }
            let share = max(Self.minSpan, rows[row][column].span / 2)
            rows[row][column].span -= share
            rows[row].insert(LivePanelSlot(panel, span: share), at: edge == .leading ? column : column + 1)
            Self.liftToMinSpan(&rows[row])
        case .above, .below:
            rows.insert([LivePanelSlot(panel, span: Self.columns)], at: edge == .above ? row : row + 1)
        }
        // Spans may differ after the round trip (out of the row and back in): that is not a move.
        guard rows.map({ $0.map(\.panel) }) != before.map({ $0.map(\.panel) }) else { return nil }
        return rows
    }

    // MARK: Resizing

    /// The edge between `panel` and its right-hand neighbour in the same row moves so that `panel` is
    /// `span` columns wide; the neighbour gives or takes the difference. Clamped so both stay at
    /// `minSpan` or more. Does nothing for the last panel of a row.
    public mutating func setSpan(_ span: Int, of panel: LivePanel) {
        // The rows are the list cut in pieces: the right-hand neighbour is the next slot.
        guard let range = spanRange(of: panel), let i = index(of: panel) else { return }
        let next = min(max(span, range.lowerBound), range.upperBound)
        slots[i + 1].span += slots[i].span - next
        slots[i].span = next
    }

    /// The spans `setSpan` accepts for `panel`; nil for the last panel of a row and for a hidden one.
    public func spanRange(of panel: LivePanel) -> ClosedRange<Int>? {
        let rows = rows
        guard let (row, column) = Self.position(of: panel, in: rows), column + 1 < rows[row].count else { return nil }
        return Self.minSpan...(rows[row][column].span + rows[row][column + 1].span - Self.minSpan)
    }

    // MARK: Hiding and showing

    /// Takes `panel` out of the window. Its columns go to the neighbour on its left, or on its right
    /// when it was the first of its row; a row left empty disappears.
    public mutating func hide(_ panel: LivePanel) {
        guard panel.canHide, contains(panel) else { return }
        var rows = rows
        Self.take(panel, outOf: &rows)
        slots = Self.normalized(rows.flatMap { $0 })
    }

    /// Shows a hidden panel at the end, at full width.
    public mutating func show(_ panel: LivePanel) {
        guard !contains(panel) else { return }
        slots = Self.normalized(slots + [LivePanelSlot(panel, span: Self.columns)])
    }

    // MARK: Reading order

    /// Moves `panel` to the position of `target` in the reading order. Rows are wrapped again and
    /// filled: use `place` to choose a row.
    public mutating func move(_ panel: LivePanel, to target: LivePanel) {
        guard panel != target, let from = index(of: panel), let to = index(of: target) else { return }
        var list = slots
        list.insert(list.remove(at: from), at: to)
        slots = Self.normalized(list)
    }

    /// Moves `panel` one place earlier (-1) or later (+1) in the reading order. Rows are wrapped again
    /// and filled, like `move`.
    public mutating func shift(_ panel: LivePanel, by offset: Int) {
        guard let from = index(of: panel) else { return }
        let to = min(max(from + offset, 0), slots.count - 1)
        guard to != from else { return }
        var list = slots
        list.swapAt(from, to)
        slots = Self.normalized(list)
    }

    public func canShift(_ panel: LivePanel, by offset: Int) -> Bool {
        guard let i = index(of: panel) else { return false }
        return slots.indices.contains(i + offset)
    }

    // MARK: Rules

    static func clampSpan(_ span: Int) -> Int { min(max(span, minSpan), columns) }

    /// One slot per panel, spans in range, the performance panel always present, and every row full:
    /// the last panel of a row that falls short is widened. Normalising a second time changes nothing.
    static func normalized(_ slots: [LivePanelSlot]) -> [LivePanelSlot] {
        var seen = Set<LivePanel>()
        var result = slots.filter { seen.insert($0.panel).inserted }.map { LivePanelSlot($0.panel, span: $0.span) }
        if !seen.contains(.performance) { result.append(LivePanelSlot(.performance, span: columns)) }
        return wrapped(result).flatMap { row in
            var row = row
            // A wrapped row never holds more than 12 columns, so this only ever widens.
            row[row.count - 1].span += columns - row.reduce(0) { $0 + $1.span }
            return row
        }
    }

    /// The list cut in rows: a new row starts when the next panel does not fit. No row is empty.
    private static func wrapped(_ slots: [LivePanelSlot]) -> [[LivePanelSlot]] {
        var rows: [[LivePanelSlot]] = []
        var current: [LivePanelSlot] = []
        var used = 0
        for slot in slots {
            if used + slot.span > columns, !current.isEmpty {
                rows.append(current)
                current = []
                used = 0
            }
            current.append(slot)
            used += slot.span
        }
        if !current.isEmpty { rows.append(current) }
        return rows
    }

    /// Takes `panel` out of its row. Its columns go to the neighbour on its left, or on its right when
    /// it was the first; a row left empty disappears. The other rows are not touched.
    private static func take(_ panel: LivePanel, outOf rows: inout [[LivePanelSlot]]) {
        guard let (row, column) = position(of: panel, in: rows) else { return }
        let freed = rows[row].remove(at: column).span
        if rows[row].isEmpty {
            rows.remove(at: row)
        } else {
            rows[row][max(column - 1, 0)].span += freed
        }
    }

    /// Brings every panel of a full row up to `minSpan`, a column at a time from the widest one (the
    /// leftmost of two that are as wide). Ends at once for a row of four panels or fewer.
    private static func liftToMinSpan(_ row: inout [LivePanelSlot]) {
        while let short = row.firstIndex(where: { $0.span < minSpan }) {
            var widest = 0
            for i in row.indices where row[i].span > row[widest].span { widest = i }
            guard row[widest].span > minSpan else { return }
            row[widest].span -= 1
            row[short].span += 1
        }
    }

    private static func position(of panel: LivePanel, in rows: [[LivePanelSlot]]) -> (row: Int, column: Int)? {
        for (row, slots) in rows.enumerated() {
            if let column = slots.firstIndex(where: { $0.panel == panel }) { return (row, column) }
        }
        return nil
    }

    private func index(of panel: LivePanel) -> Int? { slots.firstIndex { $0.panel == panel } }

    // MARK: Codable

    private enum CodingKeys: String, CodingKey { case slots, version }
    private enum SlotKeys: String, CodingKey { case panel, span }

    /// Unknown panels (from a newer Sidechain) and malformed entries are skipped instead of failing.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        var list = try container.nestedUnkeyedContainer(forKey: .slots)
        var slots: [LivePanelSlot] = []
        while !list.isAtEnd {
            guard let entry = try? list.nestedContainer(keyedBy: SlotKeys.self) else {
                _ = try? list.decode(AnyDecodable.self)
                continue
            }
            guard let raw = try? entry.decode(String.self, forKey: .panel), let panel = LivePanel(rawValue: raw) else { continue }
            let span = (try? entry.decode(Int.self, forKey: .span)) ?? Self.columns
            slots.append(LivePanelSlot(panel, span: span))
        }
        let version = (try? container.decodeIfPresent(Int.self, forKey: .version)) ?? 1
        if version < 2, !slots.contains(where: { $0.panel == .track }) {
            slots.insert(LivePanelSlot(.track, span: Self.columns), at: 0)
        }
        self.init(slots)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(slots, forKey: .slots)
        try container.encode(Self.currentVersion, forKey: .version)
    }

    /// Reads a saved layout; anything unreadable falls back to `standard`.
    public static func decodeSaved(_ data: Data?) -> LiveLayout {
        guard let data, let layout = try? JSONDecoder().decode(LiveLayout.self, from: data) else { return .standard }
        return layout
    }
}

/// Consumes one element of any shape from an unkeyed container.
private struct AnyDecodable: Decodable {
    init(from decoder: Decoder) throws {}
}
