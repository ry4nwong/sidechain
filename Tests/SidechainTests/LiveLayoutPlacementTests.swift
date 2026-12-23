import XCTest
@testable import SidechainEngine

/// Layout mode: every row is full, a panel is placed beside, above or below another one, and the edge
/// between two panels of a row is dragged.
final class LiveLayoutPlacementTests: XCTestCase {
    private typealias Slot = LivePanelSlot

    private func spans(_ layout: LiveLayout) -> [[Int]] { layout.rows.map { $0.map(\.span) } }
    private func panels(_ layout: LiveLayout) -> [[LivePanel]] { layout.rows.map { $0.map(\.panel) } }

    /// tempo 3 and stage 9 share the second row of the standard layout.
    private let standard = LiveLayout.standard

    // MARK: Every row is full

    func testEveryRowOfEveryPresetIsFull() {
        for preset in LiveLayout.Preset.allCases {
            for row in preset.layout.rows { XCTAssertEqual(row.map(\.span).reduce(0, +), LiveLayout.columns, "\(preset)") }
        }
        XCTAssertEqual(LiveLayout.minSpan, 3)
        XCTAssertEqual(LiveLayout.maxPanelsInRow, 4)
    }

    func testAShortRowIsFilledByItsLastPanel() {
        let layout = LiveLayout([
            Slot(.tempo, span: 3), Slot(.stage, span: 6), Slot(.scenes, span: 8), Slot(.performance, span: 12),
        ])
        XCTAssertEqual(
            layout.rows, [[Slot(.tempo, span: 3), Slot(.stage, span: 9)], [Slot(.scenes, span: 12)], [Slot(.performance, span: 12)]])
        XCTAssertEqual(LiveLayout(layout.slots), layout, "a full layout is left as it is")
    }

    /// A layout saved by a build that allowed short rows: the same panels share the same rows, the last
    /// one of each row is widened, and what is written back loads identically.
    func testAShortSavedRowIsFilledOnLoadAndLoadsTheSameASecondTime() throws {
        let saved =
            #"{"version":2,"slots":[{"panel":"tempo","span":3},{"panel":"stage","span":6},{"panel":"scenes","span":8},"#
            + #"{"panel":"customScenes","span":4},{"panel":"laser","span":4},{"panel":"performance","span":12}]}"#
        let first = LiveLayout.decodeSaved(Data(saved.utf8))
        XCTAssertEqual(panels(first), [[.tempo, .stage], [.scenes, .customScenes], [.laser], [.performance]])
        XCTAssertEqual(spans(first), [[3, 9], [8, 4], [12], [12]])

        let second = LiveLayout.decodeSaved(try JSONEncoder().encode(first))
        XCTAssertEqual(second, first)
        XCTAssertEqual(LiveLayout.decodeSaved(try JSONEncoder().encode(second)), first)

        // The same from before the Track panel (no version): the panel is added on top, and the rows are filled.
        let older = #"{"slots":[{"panel":"stage","span":8},{"panel":"tempo","span":3},{"panel":"performance","span":9}]}"#
        let decoded = LiveLayout.decodeSaved(Data(older.utf8))
        XCTAssertEqual(panels(decoded), [[.track], [.stage, .tempo], [.performance]])
        XCTAssertEqual(spans(decoded), [[12], [8, 4], [12]])
        XCTAssertEqual(LiveLayout.decodeSaved(try JSONEncoder().encode(decoded)), decoded)
    }

    /// What is written is still a list of `panel` and `span`, with the version beside it.
    func testTheSavedShapeIsUnchanged() throws {
        var layout = LiveLayout([Slot(.tempo, span: 3), Slot(.stage, span: 9), Slot(.performance, span: 12)])
        layout.setSpan(4, of: .tempo)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let written = try XCTUnwrap(String(data: try encoder.encode(layout), encoding: .utf8))
        XCTAssertEqual(
            written,
            #"{"slots":[{"panel":"tempo","span":4},{"panel":"stage","span":8},{"panel":"performance","span":12}],"version":2}"#)
    }

    // MARK: Taking a panel out

    func testTakingAPanelOutGivesItsColumnsToTheLeftNeighbour() {
        let row = LiveLayout([Slot(.tempo, span: 3), Slot(.stage, span: 5), Slot(.laser, span: 4), Slot(.performance, span: 12)])
        var layout = row
        layout.hide(.laser)
        XCTAssertEqual(layout.rows.first, [Slot(.tempo, span: 3), Slot(.stage, span: 9)])
        layout = row
        layout.hide(.stage)
        XCTAssertEqual(layout.rows.first, [Slot(.tempo, span: 8), Slot(.laser, span: 4)])
        layout = row
        layout.hide(.tempo)
        XCTAssertEqual(layout.rows.first, [Slot(.stage, span: 8), Slot(.laser, span: 4)], "the first of a row gives to its right")

        layout = standard
        layout.hide(.scenes)
        XCTAssertEqual(panels(layout), [[.track], [.tempo, .stage], [.customScenes], [.performance]], "a row left empty disappears")
    }

    /// Hiding never lets a panel of the next row move up into the room that is left.
    func testHidingKeepsTheOtherPanelsInTheirRows() {
        let layout = LiveLayout([
            Slot(.tempo, span: 3), Slot(.laser, span: 3), Slot(.stage, span: 6), Slot(.scenes, span: 3), Slot(.customScenes, span: 9),
            Slot(.performance, span: 12),
        ])
        var hidden = layout
        hidden.hide(.laser)
        XCTAssertEqual(panels(hidden), [[.tempo, .stage], [.scenes, .customScenes], [.performance]])
        XCTAssertEqual(spans(hidden), [[6, 6], [3, 9], [12]])
        XCTAssertEqual(layout.hiding([.laser]), hidden, "what the window leaves out follows the same rule")
        XCTAssertEqual(spans(layout.hiding([.tempo, .laser, .performance])), [[12], [3, 9], [12]])
    }

    // MARK: Placing

    func testPlacingBesideAPanelSplitsItsSpan() {
        var layout = standard
        layout.place(.scenes, .trailing, of: .stage)
        XCTAssertEqual(
            layout.rows[1], [Slot(.tempo, span: 3), Slot(.stage, span: 5), Slot(.scenes, span: 4)],
            "half of 9, rounded down, for the newcomer")
        XCTAssertEqual(panels(layout), [[.track], [.tempo, .stage, .scenes], [.customScenes], [.performance]])

        layout = standard
        layout.place(.scenes, .leading, of: .track)
        XCTAssertEqual(layout.rows[0], [Slot(.scenes, span: 6), Slot(.track, span: 6)])
        XCTAssertEqual(panels(layout), [[.scenes, .track], [.tempo, .stage], [.customScenes], [.performance]])

        // Within a row: the panel is taken out first (its columns go to its left), then splits the target.
        layout = standard
        layout.place(.stage, .leading, of: .tempo)
        XCTAssertEqual(layout.rows[1], [Slot(.stage, span: 6), Slot(.tempo, span: 6)])
    }

    /// A target that is too narrow to be halved keeps three columns: the rest comes from the widest
    /// other panels of the row.
    func testPlacingBesideANarrowPanelTakesColumnsFromTheWidest() {
        var layout = standard
        layout.place(.scenes, .leading, of: .tempo)
        XCTAssertEqual(layout.rows[1], [Slot(.scenes, span: 3), Slot(.tempo, span: 3), Slot(.stage, span: 6)])

        // Into a row of three.
        layout = LiveLayout([
            Slot(.tempo, span: 4), Slot(.stage, span: 4), Slot(.scenes, span: 4), Slot(.laser, span: 12), Slot(.performance, span: 12),
        ])
        layout.place(.laser, .trailing, of: .stage)
        XCTAssertEqual(
            layout.rows,
            [
                [Slot(.tempo, span: 3), Slot(.stage, span: 3), Slot(.laser, span: 3), Slot(.scenes, span: 3)],
                [Slot(.performance, span: 12)],
            ])

        layout = LiveLayout([
            Slot(.tempo, span: 3), Slot(.stage, span: 5), Slot(.scenes, span: 4), Slot(.laser, span: 12), Slot(.performance, span: 12),
        ])
        layout.place(.laser, .leading, of: .scenes)
        XCTAssertEqual(layout.rows[0], [Slot(.tempo, span: 3), Slot(.stage, span: 3), Slot(.laser, span: 3), Slot(.scenes, span: 3)])
    }

    func testARowNeverTakesAFifthPanel() {
        var layout = LiveLayout([
            Slot(.tempo, span: 3), Slot(.stage, span: 3), Slot(.scenes, span: 3), Slot(.customScenes, span: 3), Slot(.laser, span: 12),
            Slot(.performance, span: 12),
        ])
        let before = layout
        for target in [LivePanel.tempo, .stage, .scenes, .customScenes] {
            XCTAssertFalse(layout.canPlace(.laser, .leading, of: target))
            XCTAssertFalse(layout.canPlace(.laser, .trailing, of: target))
            layout.place(.laser, .trailing, of: target)
            XCTAssertEqual(layout, before)
        }
        XCTAssertTrue(layout.canPlace(.laser, .above, of: .tempo), "a row of its own is always possible")

        // A panel of the row itself is not a fifth one: it moves inside the row.
        XCTAssertTrue(layout.canPlace(.customScenes, .leading, of: .tempo))
        layout.place(.customScenes, .leading, of: .tempo)
        XCTAssertEqual(panels(layout)[0], [.customScenes, .tempo, .stage, .scenes])
        XCTAssertEqual(spans(layout)[0], [3, 3, 3, 3])
    }

    func testPlacingAboveOrBelowMakesAFullWidthRow() {
        var layout = standard
        layout.place(.tempo, .below, of: .scenes)
        XCTAssertEqual(panels(layout), [[.track], [.stage], [.scenes], [.tempo], [.customScenes], [.performance]])
        XCTAssertEqual(spans(layout), [[12], [12], [12], [12], [12], [12]])

        layout = standard
        layout.place(.performance, .above, of: .track)
        XCTAssertEqual(panels(layout).first, [.performance])
        XCTAssertEqual(panels(layout).last, [.customScenes])

        // Above or below a panel of a shared row: outside that row, not inside it.
        layout = standard
        layout.place(.scenes, .above, of: .stage)
        XCTAssertEqual(panels(layout), [[.track], [.scenes], [.tempo, .stage], [.customScenes], [.performance]])
        layout.place(.stage, .below, of: .tempo)
        XCTAssertEqual(panels(layout), [[.track], [.scenes], [.tempo], [.stage], [.customScenes], [.performance]])
    }

    func testAMoveThatChangesNothingIsRefused() {
        let unchanged: [(LivePanel, LiveLayout.Edge, LivePanel)] = [
            (.tempo, .leading, .stage), (.stage, .trailing, .tempo),  // already on that side
            (.track, .above, .tempo), (.track, .above, .stage), (.scenes, .below, .stage), (.scenes, .above, .customScenes),
            (.tempo, .leading, .tempo), (.tempo, .above, .tempo),  // onto itself
            (.laser, .above, .track), (.track, .below, .laser), (.laser, .leading, .laser),  // hidden
        ]
        for (panel, edge, target) in unchanged {
            XCTAssertFalse(standard.canPlace(panel, edge, of: target), "\(panel) \(edge) \(target)")
            var layout = standard
            layout.place(panel, edge, of: target)
            XCTAssertEqual(layout, standard, "\(panel) \(edge) \(target)")
        }
        XCTAssertTrue(standard.canPlace(.stage, .leading, of: .tempo))
        XCTAssertTrue(standard.canPlace(.tempo, .trailing, of: .stage))
        XCTAssertTrue(standard.canPlace(.tempo, .above, of: .stage), "out of the row it shares")
        XCTAssertTrue(standard.canPlace(.track, .below, of: .tempo))
    }

    // MARK: Resizing

    func testSetSpanMovesTheEdgeBetweenAPanelAndItsRightNeighbour() {
        var layout = standard
        XCTAssertEqual(layout.spanRange(of: .tempo), 3...9)
        layout.setSpan(5, of: .tempo)
        XCTAssertEqual(layout.rows[1], [Slot(.tempo, span: 5), Slot(.stage, span: 7)])
        layout.setSpan(1, of: .tempo)
        XCTAssertEqual(spans(layout)[1], [3, 9], "three columns at least")
        layout.setSpan(40, of: .tempo)
        XCTAssertEqual(spans(layout)[1], [9, 3], "and three for the neighbour")
        XCTAssertEqual(panels(layout), panels(standard))

        // Only the two panels at the edge change.
        layout = LiveLayout([Slot(.tempo, span: 4), Slot(.stage, span: 4), Slot(.scenes, span: 4), Slot(.performance, span: 12)])
        XCTAssertEqual(layout.spanRange(of: .tempo), 3...5)
        XCTAssertEqual(layout.spanRange(of: .stage), 3...5)
        layout.setSpan(9, of: .tempo)
        XCTAssertEqual(spans(layout)[0], [5, 3, 4])
        layout.setSpan(4, of: .stage)
        XCTAssertEqual(spans(layout)[0], [5, 4, 3])
    }

    func testSetSpanDoesNothingForTheLastPanelOfARow() {
        var layout = standard
        for panel in [LivePanel.stage, .track, .performance, .laser] {
            XCTAssertNil(layout.spanRange(of: panel), "\(panel)")
            layout.setSpan(6, of: panel)
            XCTAssertEqual(layout, standard, "\(panel)")
        }
    }

    func testADraggedEdgeMovesByWholeColumns() {
        // 1186 pt of row and 14 pt gaps: a column and its gap are 100 pt.
        let pitch = LiveLayout.columnPitch(rowWidth: 1186, gap: 14)
        XCTAssertEqual(pitch, 100, accuracy: 1e-9)
        XCTAssertEqual(LiveLayout.width(ofSpan: 3, rowWidth: 1186, gap: 14), 286, accuracy: 1e-9)
        XCTAssertEqual(LiveLayout.width(ofSpan: 12, rowWidth: 1186, gap: 14), 1186, accuracy: 1e-9)
        XCTAssertEqual(LiveLayout.width(ofSpan: 3, rowWidth: 0, gap: 14), 28, "no room: its two gaps, never less")
        XCTAssertEqual(LiveLayout.span(4, draggedBy: 0, pitch: pitch), 4)
        XCTAssertEqual(LiveLayout.span(4, draggedBy: 49, pitch: pitch), 4)
        XCTAssertEqual(LiveLayout.span(4, draggedBy: 51, pitch: pitch), 5)
        XCTAssertEqual(LiveLayout.span(4, draggedBy: -260, pitch: pitch), 1, "setSpan does the clamping")
        XCTAssertEqual(LiveLayout.span(4, draggedBy: 300, pitch: 0), 4, "no width yet: nothing moves")
        XCTAssertEqual(LiveLayout.span(4, draggedBy: .nan, pitch: pitch), 4)
        XCTAssertEqual(LiveLayout.span(4, draggedBy: .infinity, pitch: pitch), 4)
    }

    // MARK: Reading order (VoiceOver actions, the command search)

    func testMoveAndShiftLeaveEveryRowFull() {
        var layout = standard
        layout.shift(.track, by: 1)
        XCTAssertEqual(layout.visiblePanels, [.tempo, .track, .stage, .scenes, .customScenes, .performance])
        assertSound(layout)
        layout.move(.performance, to: .tempo)
        XCTAssertEqual(layout.visiblePanels.first, .performance)
        assertSound(layout)
        layout.show(.laser)
        XCTAssertEqual(layout.rows.last, [Slot(.laser, span: 12)])
        assertSound(layout)
    }

    // MARK: Any sequence of edits

    /// Flatten then wrap gives the same rows back, whatever was done: nothing ever jumps to another row
    /// by itself. 200 valid operations from each of a few seeds.
    func testRowsSurviveAnySequenceOfEdits() throws {
        // Beside twice as often as above or below, so rows are shared and there are edges to drag.
        let sides: [LiveLayout.Edge] = [.leading, .trailing, .leading, .trailing, .above, .below]
        var allPlaced = 0, allResized = 0
        for seed in UInt64(1)...12 {
            var random = SeededGenerator(seed: seed)
            var layout = LiveLayout.standard
            var placed = 0, resized = 0, done = 0
            while done < 200 {
                let before = layout
                let visible = layout.visiblePanels
                let panel = try XCTUnwrap(visible.randomElement(using: &random))
                switch Int.random(in: 0..<14, using: &random) {
                case 0..<6:
                    let target = try XCTUnwrap(visible.randomElement(using: &random))
                    let edge = try XCTUnwrap(sides.randomElement(using: &random))
                    let allowed = layout.canPlace(panel, edge, of: target)
                    layout.place(panel, edge, of: target)
                    guard allowed else {
                        XCTAssertEqual(layout, before, "seed \(seed): a refused move changed the layout")
                        continue
                    }
                    assertPlaced(panel, edge, of: target, in: layout, "seed \(seed)")
                    XCTAssertNotEqual(panels(layout), panels(before), "seed \(seed): an allowed move changed nothing")
                    XCTAssertEqual(Set(layout.visiblePanels), Set(visible))
                    placed += 1
                case 6..<9:
                    let span = Int.random(in: 0...14, using: &random)
                    guard let range = layout.spanRange(of: panel) else {
                        layout.setSpan(span, of: panel)
                        XCTAssertEqual(layout, before)
                        continue
                    }
                    layout.setSpan(span, of: panel)
                    XCTAssertEqual(layout.span(of: panel), min(max(span, range.lowerBound), range.upperBound))
                    XCTAssertEqual(panels(layout), panels(before), "seed \(seed): resizing moved a panel")
                    resized += 1
                case 9:
                    layout.hide(panel)
                    XCTAssertEqual(layout.contains(panel), !panel.canHide)
                case 10..<12:
                    guard let hidden = layout.hiddenPanels.randomElement(using: &random) else { continue }
                    layout.show(hidden)
                    XCTAssertEqual(layout.rows.last, [Slot(hidden, span: 12)])
                case 12:
                    layout.shift(panel, by: Bool.random(using: &random) ? 1 : -1)
                default:
                    layout.move(panel, to: try XCTUnwrap(visible.randomElement(using: &random)))
                }
                assertSound(layout, "seed \(seed) after \(done) edits")
                done += 1
            }
            allPlaced += placed
            allResized += resized
        }
        // The sequences are fixed by their seeds: these only say that they are made of real edits.
        XCTAssertGreaterThan(allPlaced, 1000)
        XCTAssertGreaterThan(allResized, 150)
    }

    /// Every row full, four panels a row at most, three columns a panel at least, no panel twice,
    /// Performance there, and the same layout again from its own flat list and from its own JSON.
    private func assertSound(_ layout: LiveLayout, _ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
        for row in layout.rows {
            XCTAssertEqual(row.map(\.span).reduce(0, +), LiveLayout.columns, "\(message): \(row)", file: file, line: line)
            XCTAssertLessThanOrEqual(row.count, LiveLayout.maxPanelsInRow, message, file: file, line: line)
            XCTAssertTrue(row.allSatisfy { $0.span >= LiveLayout.minSpan }, "\(message): \(row)", file: file, line: line)
        }
        XCTAssertEqual(layout.rows.flatMap { $0 }, layout.slots, message, file: file, line: line)
        XCTAssertEqual(Set(layout.visiblePanels).count, layout.visiblePanels.count, message, file: file, line: line)
        XCTAssertTrue(layout.contains(.performance), message, file: file, line: line)
        XCTAssertEqual(LiveLayout(layout.slots), layout, message, file: file, line: line)
        let data = try? JSONEncoder().encode(layout)
        XCTAssertEqual(LiveLayout.decodeSaved(data), layout, message, file: file, line: line)
    }

    private func assertPlaced(
        _ panel: LivePanel, _ edge: LiveLayout.Edge, of target: LivePanel, in layout: LiveLayout, _ message: String,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        let rows = panels(layout)
        guard let row = rows.firstIndex(where: { $0.contains(panel) }), let targetRow = rows.firstIndex(where: { $0.contains(target) }),
            let column = rows[row].firstIndex(of: panel), let targetColumn = rows[targetRow].firstIndex(of: target)
        else { return XCTFail("\(message): \(panel) or \(target) is gone", file: file, line: line) }
        switch edge {
        case .leading:
            XCTAssertEqual([row, column], [targetRow, targetColumn - 1], message, file: file, line: line)
        case .trailing:
            XCTAssertEqual([row, column], [targetRow, targetColumn + 1], message, file: file, line: line)
        case .above:
            XCTAssertEqual(rows[row], [panel], message, file: file, line: line)
            XCTAssertEqual(row, targetRow - 1, message, file: file, line: line)
        case .below:
            XCTAssertEqual(rows[row], [panel], message, file: file, line: line)
            XCTAssertEqual(row, targetRow + 1, message, file: file, line: line)
        }
    }

    // MARK: Where a drag lands

    /// A 1200 pt wide grid without gaps: 100 pt a column, 100 pt a row.
    private func frames(_ layout: LiveLayout) -> [LivePanel: CGRect] {
        var frames: [LivePanel: CGRect] = [:]
        for (index, row) in layout.rows.enumerated() {
            var x = 0.0
            for slot in row {
                frames[slot.panel] = CGRect(x: x, y: Double(index) * 100, width: Double(slot.span) * 100, height: 100)
                x += Double(slot.span) * 100
            }
        }
        return frames
    }

    /// Standard layout: track at y 0, tempo (x 0..<300) and stage (x 300..<1200) at y 100, scenes at y 200,
    /// my scenes at y 300, performance at y 400.
    func testADropPicksTheSideByQuartersAndAboveOrBelowByHalves() {
        let frames = frames(standard)
        func drop(_ panel: LivePanel, _ x: Double, _ y: Double) -> LiveDrop? {
            standard.drop(of: panel, at: CGPoint(x: x, y: y), frames: frames)
        }
        XCTAssertEqual(drop(.performance, 200, 250), LiveDrop(target: .scenes, edge: .leading), "left quarter")
        XCTAssertEqual(drop(.performance, 1000, 250), LiveDrop(target: .scenes, edge: .trailing), "right quarter")
        XCTAssertEqual(drop(.performance, 600, 220), LiveDrop(target: .scenes, edge: .above))
        XCTAssertEqual(drop(.performance, 600, 280), LiveDrop(target: .scenes, edge: .below))
        XCTAssertEqual(drop(.performance, 310, 280), LiveDrop(target: .scenes, edge: .below), "just past the quarter")
        XCTAssertEqual(drop(.scenes, 350, 150), LiveDrop(target: .stage, edge: .leading), "the quarters are the target's own")
        XCTAssertEqual(drop(.scenes, 1150, 150), LiveDrop(target: .stage, edge: .trailing))
        XCTAssertEqual(drop(.scenes, 50, 190), LiveDrop(target: .tempo, edge: .leading))
    }

    func testADropIsNilOverTheDraggedPanelAndWhereNothingWouldChange() {
        let frames = frames(standard)
        XCTAssertNil(standard.drop(of: .scenes, at: CGPoint(x: 600, y: 250), frames: frames), "over itself")
        XCTAssertNil(standard.drop(of: .scenes, at: CGPoint(x: 10, y: 250), frames: frames), "over itself, at its side")
        XCTAssertNil(standard.drop(of: .track, at: CGPoint(x: 150, y: 120), frames: frames), "already the row above")
        XCTAssertNil(standard.drop(of: .scenes, at: CGPoint(x: 600, y: 180), frames: frames), "already the row below")
        XCTAssertNil(standard.drop(of: .laser, at: CGPoint(x: 600, y: 250), frames: frames), "a hidden panel is not dragged")
        XCTAssertNil(standard.drop(of: .scenes, at: CGPoint(x: 600, y: 50), frames: [:]), "no frames yet")
        XCTAssertNil(standard.drop(of: .scenes, at: CGPoint(x: Double.nan, y: 50), frames: frames))
    }

    /// A side that cannot take the panel gives above or below, by the half the pointer is in.
    func testADropFallsBackToAboveOrBelowWhenTheSideCannotTakeThePanel() {
        // Tempo is already left of stage: its left quarter means a row of its own.
        var frames = frames(standard)
        XCTAssertEqual(standard.drop(of: .tempo, at: CGPoint(x: 350, y: 120), frames: frames), LiveDrop(target: .stage, edge: .above))
        XCTAssertEqual(standard.drop(of: .tempo, at: CGPoint(x: 350, y: 180), frames: frames), LiveDrop(target: .stage, edge: .below))

        // A row that is full of panels.
        let full = LiveLayout([
            Slot(.tempo, span: 3), Slot(.stage, span: 3), Slot(.scenes, span: 3), Slot(.customScenes, span: 3), Slot(.laser, span: 12),
            Slot(.performance, span: 12),
        ])
        frames = self.frames(full)
        XCTAssertEqual(full.drop(of: .performance, at: CGPoint(x: 10, y: 20), frames: frames), LiveDrop(target: .tempo, edge: .above))
        XCTAssertEqual(full.drop(of: .performance, at: CGPoint(x: 590, y: 80), frames: frames), LiveDrop(target: .stage, edge: .below))
        XCTAssertNil(full.drop(of: .laser, at: CGPoint(x: 10, y: 80), frames: frames), "the side is full and it is already the row below")
    }

    func testADropOutsideEveryPanelGoesToTheNearestOne() {
        var frames = frames(standard)
        XCTAssertEqual(standard.drop(of: .track, at: CGPoint(x: 600, y: 900), frames: frames), LiveDrop(target: .performance, edge: .below))
        XCTAssertEqual(standard.drop(of: .scenes, at: CGPoint(x: -40, y: 150), frames: frames), LiveDrop(target: .tempo, edge: .leading))
        XCTAssertEqual(standard.drop(of: .scenes, at: CGPoint(x: 1300, y: 150), frames: frames), LiveDrop(target: .stage, edge: .trailing))
        XCTAssertEqual(standard.drop(of: .performance, at: CGPoint(x: 600, y: -30), frames: frames), LiveDrop(target: .track, edge: .above))

        // In the gap between two panels of a row: the nearer one.
        frames[.tempo] = CGRect(x: 0, y: 100, width: 280, height: 100)
        XCTAssertEqual(standard.drop(of: .scenes, at: CGPoint(x: 284, y: 150), frames: frames), LiveDrop(target: .tempo, edge: .trailing))
        XCTAssertEqual(standard.drop(of: .scenes, at: CGPoint(x: 296, y: 150), frames: frames), LiveDrop(target: .stage, edge: .leading))
        XCTAssertNil(standard.drop(of: .tempo, at: CGPoint(x: 284, y: 150), frames: frames), "nearest to itself")

        // A panel that has no size yet is never a target.
        frames[.track] = .zero
        XCTAssertEqual(standard.drop(of: .performance, at: CGPoint(x: 140, y: 0), frames: frames), LiveDrop(target: .tempo, edge: .above))
    }

    // MARK: The landing bar and the resize handles

    /// Frames with a 20 pt gap: tempo and stage share a row 100 pt high at y 120, track is the row above.
    private var gappedFrames: [LivePanel: CGRect] {
        [
            .track: CGRect(x: 0, y: 0, width: 1200, height: 100),
            .tempo: CGRect(x: 0, y: 120, width: 285, height: 60),
            .stage: CGRect(x: 305, y: 120, width: 895, height: 100),
            .scenes: CGRect(x: 0, y: 240, width: 1200, height: 100),
        ]
    }

    func testTheLandingBarLiesInTheGapWhereThePanelWillBe() {
        let frames = gappedFrames
        func marker(_ target: LivePanel, _ edge: LiveLayout.Edge) -> CGRect? {
            standard.marker(for: LiveDrop(target: target, edge: edge), frames: frames, gap: 20, thickness: 4)
        }
        // Beside a panel: in the gap on that side, as high as the row (not as the panel, which may be shorter).
        XCTAssertEqual(marker(.tempo, .trailing), CGRect(x: 293, y: 120, width: 4, height: 100))
        XCTAssertEqual(marker(.stage, .leading), CGRect(x: 293, y: 120, width: 4, height: 100))
        XCTAssertEqual(marker(.tempo, .leading), CGRect(x: -12, y: 120, width: 4, height: 100))
        XCTAssertEqual(marker(.stage, .trailing), CGRect(x: 1208, y: 120, width: 4, height: 100))
        // Above or below: across the whole grid, in the gap over or under the target's row.
        XCTAssertEqual(marker(.tempo, .above), CGRect(x: 0, y: 108, width: 1200, height: 4))
        XCTAssertEqual(marker(.tempo, .below), CGRect(x: 0, y: 228, width: 1200, height: 4), "under the row, not under the short panel")
        XCTAssertEqual(marker(.track, .above), CGRect(x: 0, y: -12, width: 1200, height: 4))
        XCTAssertNil(marker(.laser, .above), "a hidden target")
        XCTAssertNil(standard.marker(for: LiveDrop(target: .tempo, edge: .above), frames: [:], gap: 20))
    }

    func testAResizeHandleSitsInEveryGapBetweenTwoPanelsOfARow() {
        XCTAssertEqual(
            standard.resizeHandles(frames: gappedFrames, width: 12),
            [LiveResizeHandle(panel: .tempo, frame: CGRect(x: 289, y: 120, width: 12, height: 100))])

        let three = LiveLayout([Slot(.tempo, span: 4), Slot(.stage, span: 4), Slot(.scenes, span: 4), Slot(.performance, span: 12)])
        let frames: [LivePanel: CGRect] = [
            .tempo: CGRect(x: 0, y: 0, width: 380, height: 80), .stage: CGRect(x: 410, y: 0, width: 380, height: 200),
            .scenes: CGRect(x: 820, y: 0, width: 380, height: 90), .performance: CGRect(x: 0, y: 230, width: 1200, height: 70),
        ]
        XCTAssertEqual(
            three.resizeHandles(frames: frames, width: 12),
            [
                LiveResizeHandle(panel: .tempo, frame: CGRect(x: 389, y: 0, width: 12, height: 200)),
                LiveResizeHandle(panel: .stage, frame: CGRect(x: 799, y: 0, width: 12, height: 200)),
            ])
        XCTAssertEqual(three.resizeHandles(frames: [:], width: 12), [], "no frames yet")
        XCTAssertEqual(LiveLayout.Preset.minimal.layout.resizeHandles(frames: gappedFrames, width: 12), [], "no shared row")
    }

    // MARK: The window (read from the sources: the app target has no tests of its own)

    private func source(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    /// In the narrowest window the controls reach the wordmark: it then has the same room on its left
    /// (from the window's margin) as on its right (to the first control). The room on the right is the
    /// wordmark's own padding plus the bar's spacing, with no spacer in between.
    func testTheWordmarkHasTheSameRoomOnBothSides() throws {
        let bar = try source("Sources/App/Live/TopBar.swift")
        XCTAssertTrue(bar.contains("HStack(spacing: Self.spacing) {\n            Wordmark()"))
        XCTAssertTrue(bar.contains(".padding(.leading, Self.wordmarkRoom)"))
        XCTAssertTrue(bar.contains(".padding(.trailing, Self.wordmarkRoom - Self.spacing)"))
        let controls = try XCTUnwrap(bar.range(of: "private func controls("))
        let after = try XCTUnwrap(bar.range(of: "private func tempoColor("))
        let row = String(bar[controls.upperBound..<after.lowerBound])
        XCTAssertFalse(row.contains("Spacer()"), "a spacer has a width of its own")
        XCTAssertTrue(row.contains(".frame(maxWidth: .infinity, alignment: .trailing)"), "the controls keep to the right")
    }

    /// Layout mode swaps what is between the wordmark and Blackout. Blackout is in neither of the two
    /// rows: it is in the bar itself, once, so it is there in both modes.
    func testBlackoutStaysInTheTopBarInLayoutMode() throws {
        let bar = try source("Sources/App/Live/TopBar.swift")
        let body = try XCTUnwrap(bar.range(of: "var body: some View {"))
        let controls = try XCTUnwrap(bar.range(of: "private func controls("))
        let layoutRow = try XCTUnwrap(bar.range(of: "struct LayoutBarControls: View {"))
        let lights = try XCTUnwrap(bar.range(of: "private struct LightsStatusPill"))
        XCTAssertTrue(body.upperBound < controls.lowerBound && controls.upperBound < layoutRow.lowerBound)
        XCTAssertTrue(layoutRow.upperBound < lights.lowerBound)

        let call = "TopBlackoutButton(blackout:"
        XCTAssertEqual(bar.components(separatedBy: call).count - 1, 1, "one Blackout button")
        XCTAssertTrue(bar[body.upperBound..<controls.lowerBound].contains(call), "in the bar itself")
        let barBody = String(bar[body.upperBound..<controls.lowerBound])
        let swapped = try XCTUnwrap(barBody.range(of: "if layout.editing {"))
        let blackout = try XCTUnwrap(barBody.range(of: call))
        XCTAssertTrue(
            barBody[swapped.upperBound..<blackout.lowerBound].contains(".clipped()"), "after the rows that are swapped, not in one")

        let row = String(bar[layoutRow.upperBound..<lights.lowerBound])
        for text in [
            #"Text("Layout")"#, #"Text("Drag a panel to move it. Drag between two panels to resize.")"#, "layout.layout.offeredPanels",
            "LiveLayout.Preset.allCases", #"Button("Done") { layout.setEditing(false) }"#,
        ] {
            XCTAssertTrue(row.contains(text), "the Layout row no longer has: \(text)")
        }
        XCTAssertTrue(bar[controls.upperBound..<layoutRow.lowerBound].contains("layout.setEditing(true)"), "the Layout button opens it")
    }

    /// The bar under the top bar, the arrows, the narrower and wider buttons and the drag by a handle
    /// are gone; a panel is dragged whole and the performance panel keeps its fader settings.
    func testTheOldLayoutToolsAreGone() throws {
        let grid = try source("Sources/App/Live/LiveGrid.swift")
        let window = try source("Sources/App/Live/ContentView.swift")
        for old in ["LayoutEditBar", "onDrop", "NSItemProvider", "chevron.left", "canResize", "line.3.horizontal"] {
            XCTAssertFalse(grid.contains(old), "LiveGrid.swift still has \(old)")
            XCTAssertFalse(window.contains(old), "ContentView.swift still has \(old)")
        }
        for kept in [
            "$0.place(drag.panel, drop.edge, of: drop.target)", "store.layout.drop(of: panel, at: value.location, frames: frames)",
            "$0.setSpan(wanted, of: panel)", "faders.showingSettings = true", "if panel.canHide {",
        ] {
            XCTAssertTrue(grid.contains(kept), "LiveGrid.swift no longer has: \(kept)")
        }
    }
}

/// SplitMix64: the same numbers on every run and every machine.
private struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
