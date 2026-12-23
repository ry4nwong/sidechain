import Foundation

// Layout mode's geometry, worked out without a view: where a dragged panel lands, where the bar that
// says so is drawn, where the edges that can be dragged are, and how far a dragged edge has moved.
// Points and frames are in one coordinate space (the grid's), whichever it is.

/// Where a dragged panel lands: on a side of another panel.
public struct LiveDrop: Equatable, Sendable {
    public var target: LivePanel
    public var edge: LiveLayout.Edge

    public init(target: LivePanel, edge: LiveLayout.Edge) {
        self.target = target
        self.edge = edge
    }
}

/// The edge between `panel` and its right-hand neighbour, as a strip to grab.
public struct LiveResizeHandle: Equatable, Sendable, Identifiable {
    /// The panel on the left of the edge: the one `setSpan` is called for.
    public var panel: LivePanel
    public var frame: CGRect
    public var id: LivePanel { panel }

    public init(panel: LivePanel, frame: CGRect) {
        self.panel = panel
        self.frame = frame
    }
}

extension LiveLayout {
    // MARK: Where a drag lands

    /// Where `panel` would land when let go at `point`. `frames`: every visible panel's frame, in
    /// the same coordinate space as `point`.
    ///
    /// The target is the panel under the point; outside every frame, the nearest one by distance to
    /// its rectangle. Over the left quarter of the target: leading; the right quarter: trailing;
    /// otherwise above in the top half and below in the bottom half. A side that cannot take the
    /// panel falls back to above or below by the same half. nil over the dragged panel itself and
    /// wherever `canPlace` is false.
    public func drop(of panel: LivePanel, at point: CGPoint, frames: [LivePanel: CGRect]) -> LiveDrop? {
        guard contains(panel), point.x.isFinite, point.y.isFinite else { return nil }
        // In reading order, so two panels at the same distance always give the same answer.
        var nearest: (panel: LivePanel, frame: CGRect, distance: CGFloat)?
        for slot in slots {
            guard let frame = frames[slot.panel], frame.width > 0, frame.height > 0 else { continue }
            let distance = Self.distance(from: point, to: frame)
            if distance < nearest?.distance ?? .infinity { nearest = (slot.panel, frame, distance) }
        }
        guard let nearest, nearest.panel != panel else { return nil }
        let frame = nearest.frame
        let across = (point.x - frame.minX) / frame.width
        if let side: Edge = across < 0.25 ? .leading : across > 0.75 ? .trailing : nil, canPlace(panel, side, of: nearest.panel) {
            return LiveDrop(target: nearest.panel, edge: side)
        }
        let half: Edge = point.y < frame.midY ? .above : .below
        return canPlace(panel, half, of: nearest.panel) ? LiveDrop(target: nearest.panel, edge: half) : nil
    }

    /// 0 inside the rectangle.
    private static func distance(from point: CGPoint, to frame: CGRect) -> CGFloat {
        let dx = max(frame.minX - point.x, 0, point.x - frame.maxX)
        let dy = max(frame.minY - point.y, 0, point.y - frame.maxY)
        return (dx * dx + dy * dy).squareRoot()
    }

    // MARK: The landing bar

    /// The bar that marks where `drop` lands, `thickness` thick, in the middle of the gap the panel will
    /// open: along the target's left or right edge, as high as its row; or across the whole grid, over
    /// or under its row. nil without the frames to say.
    public func marker(for drop: LiveDrop, frames: [LivePanel: CGRect], gap: CGFloat, thickness: CGFloat = 4) -> CGRect? {
        guard let target = frames[drop.target], let row = rowFrame(of: drop.target, frames: frames) else { return nil }
        let reach = (gap + thickness) / 2
        switch drop.edge {
        case .leading: return CGRect(x: target.minX - reach, y: row.minY, width: thickness, height: row.height)
        case .trailing: return CGRect(x: target.maxX + reach - thickness, y: row.minY, width: thickness, height: row.height)
        case .above, .below:
            let grid = visiblePanels.compactMap { frames[$0] }.reduce(row) { $0.union($1) }
            let y = drop.edge == .above ? row.minY - reach : row.maxY + reach - thickness
            return CGRect(x: grid.minX, y: y, width: grid.width, height: thickness)
        }
    }

    /// The frame around every panel of `panel`'s row: panels of a row can differ in height.
    private func rowFrame(of panel: LivePanel, frames: [LivePanel: CGRect]) -> CGRect? {
        guard let row = rows.first(where: { $0.contains { $0.panel == panel } }) else { return nil }
        return Self.union(row.compactMap { frames[$0.panel] })
    }

    private static func union(_ frames: [CGRect]) -> CGRect? {
        guard let first = frames.first else { return nil }
        return frames.dropFirst().reduce(first) { $0.union($1) }
    }

    // MARK: The edges to drag

    /// One strip, `width` wide and as high as the row, centred in the gap between every two neighbours
    /// of a row. Top to bottom, left to right.
    public func resizeHandles(frames: [LivePanel: CGRect], width: CGFloat = 12) -> [LiveResizeHandle] {
        rows.flatMap { row -> [LiveResizeHandle] in
            guard row.count > 1, let around = Self.union(row.compactMap { frames[$0.panel] }) else { return [] }
            return zip(row, row.dropFirst()).compactMap { left, right in
                guard let leftFrame = frames[left.panel], let rightFrame = frames[right.panel] else { return nil }
                let middle = (leftFrame.maxX + rightFrame.minX) / 2
                return LiveResizeHandle(
                    panel: left.panel, frame: CGRect(x: middle - width / 2, y: around.minY, width: width, height: around.height))
            }
        }
    }

    /// One column and one gap of a row `rowWidth` wide: how far an edge moves for one more column.
    public static func columnPitch(rowWidth: CGFloat, gap: CGFloat) -> CGFloat {
        (rowWidth + gap) / CGFloat(columns)
    }

    /// The width of a panel of `span` columns in a row `rowWidth` wide: its columns and the gaps
    /// between them.
    public static func width(ofSpan span: Int, rowWidth: CGFloat, gap: CGFloat) -> CGFloat {
        let column = max(0, (rowWidth - gap * CGFloat(columns - 1)) / CGFloat(columns))
        return column * CGFloat(span) + gap * CGFloat(span - 1)
    }

    /// The span asked of `setSpan` when the right edge of a panel that was `start` columns wide has
    /// been dragged by `distance`: whole columns, to the nearest. `setSpan` keeps it in range.
    public static func span(_ start: Int, draggedBy distance: CGFloat, pitch: CGFloat) -> Int {
        guard pitch > 0, distance.isFinite else { return start }
        let columns = (distance / pitch).rounded()
        // A window is never thousands of columns wide: this only keeps the conversion to Int safe.
        return start + Int(min(max(columns, -1000), 1000))
    }
}
