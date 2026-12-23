import XCTest
@testable import SidechainEngine

final class LiveLayoutTests: XCTestCase {
    func testStandardLayoutMatchesTheFixedWindowOfEarlierVersions() {
        let layout = LiveLayout.standard
        XCTAssertEqual(layout.visiblePanels, [.track, .tempo, .stage, .scenes, .customScenes, .performance])
        XCTAssertEqual(
            layout.rows.map { $0.map(\.panel) }, [[.track], [.tempo, .stage], [.scenes], [.customScenes], [.performance]])
        XCTAssertEqual(layout.hiddenPanels, [.laser], "the Laser panel is added by hand in Layout mode")
    }

    func testRowsWrapWhenTheNextPanelDoesNotFit() {
        let layout = LiveLayout([
            .init(.stage, span: 8), .init(.tempo, span: 4), .init(.scenes, span: 9), .init(.customScenes, span: 4),
            .init(.performance, span: 12),
        ])
        XCTAssertEqual(layout.rows.map { $0.map(\.panel) }, [[.stage, .tempo], [.scenes], [.customScenes], [.performance]])
        for row in layout.rows { XCTAssertEqual(row.map(\.span).reduce(0, +), LiveLayout.columns, "every row is full") }
        XCTAssertEqual(layout.span(of: .scenes), 12, "alone in its row: widened to fill it")
    }

    /// The user's own scenes are a tab of the Scenes panel now: the window has no My scenes panel.
    /// A layout saved with one, and every preset, is shown without it; the others stay in their rows.
    func testTheMyScenesPanelIsRetired() throws {
        XCTAssertEqual(LivePanel.retired, [.customScenes])
        for preset in LiveLayout.Preset.allCases {
            let shown = preset.layout.current
            XCTAssertFalse(shown.contains(.customScenes), preset.rawValue)
            XCTAssertEqual(shown.visiblePanels, preset.layout.visiblePanels.filter { $0 != .customScenes }, preset.rawValue)
            XCTAssertTrue(shown.rows.allSatisfy { $0.map(\.span).reduce(0, +) == LiveLayout.columns }, "every row is still full")
            XCTAssertEqual(shown.current, shown, "once is enough")
            XCTAssertFalse(shown.offeredPanels.contains(.customScenes), "Layout mode does not offer it back")
        }
        // Saved beside the Scenes panel: Scenes takes its columns.
        let saved =
            #"{"version":2,"slots":[{"panel":"stage","span":12},{"panel":"scenes","span":8},"#
            + #"{"panel":"customScenes","span":4},{"panel":"performance","span":12}]}"#
        let decoded = LiveLayout.decodeSaved(Data(saved.utf8))
        XCTAssertTrue(decoded.contains(.customScenes), "the saved layout still decodes as it was saved")
        XCTAssertEqual(decoded.current.rows.map { $0.map(\.panel) }, [[.stage], [.scenes], [.performance]])
        XCTAssertEqual(decoded.current.span(of: .scenes), 12)
        XCTAssertEqual(decoded.current.offeredPanels, [.tempo, .laser, .track])
        // A layout without it is left exactly as it is.
        let plain = LiveLayout.Preset.minimal.layout
        XCTAssertEqual(plain.current, plain)
        XCTAssertEqual(LiveLayout.standard.offeredPanels, [.laser])
    }

    func testMoveAndShiftReorderPanels() {
        var layout = LiveLayout.standard
        layout.hide(.track)
        layout.move(.performance, to: .tempo)
        XCTAssertEqual(layout.visiblePanels, [.performance, .tempo, .stage, .scenes, .customScenes])
        layout.shift(.performance, by: 1)
        XCTAssertEqual(layout.visiblePanels.prefix(2), [.tempo, .performance])
        XCTAssertFalse(layout.canShift(.tempo, by: -1))
        layout.shift(.tempo, by: -1)
        XCTAssertEqual(layout.visiblePanels.first, .tempo, "Shifting past the start is ignored")
    }

    /// The − and + buttons are gone: the edge between two panels of a row is dragged (`setSpan`, see
    /// `LiveLayoutPlacementTests`). A span is still kept between three columns and the whole row.
    func testSpansStayBetweenThreeColumnsAndTheWholeRow() {
        var layout = LiveLayout.standard
        layout.setSpan(4, of: .tempo)
        XCTAssertEqual(layout.span(of: .tempo), 4)
        XCTAssertEqual(layout.span(of: .stage), 8, "the neighbour gives the column")
        layout.setSpan(0, of: .tempo)
        XCTAssertEqual(layout.span(of: .tempo), 3)
        XCTAssertEqual(layout.spanRange(of: .tempo), 3...9)
        XCTAssertNil(layout.spanRange(of: .performance), "alone in its row: nothing to drag")
        XCTAssertEqual(LivePanelSlot(.stage, span: 40).span, 12)
        XCTAssertEqual(LivePanelSlot(.stage, span: 0).span, 3)
    }

    /// Blackout lives in the performance panel: no layout may hide it.
    func testPerformancePanelCanNeverBeHidden() throws {
        var layout = LiveLayout.standard
        layout.hide(.performance)
        XCTAssertTrue(layout.contains(.performance))
        layout.hide(.tempo)
        XCTAssertEqual(layout.hiddenPanels, [.tempo, .laser])
        XCTAssertFalse(layout.hiding([.performance, .stage]).contains(.stage))
        XCTAssertTrue(layout.hiding([.performance, .stage]).contains(.performance), "not even for a moment")
        layout.show(.tempo)
        XCTAssertEqual(layout.visiblePanels.last, .tempo)

        XCTAssertTrue(LiveLayout([.init(.stage, span: 12)]).contains(.performance))
        let saved = Data(#"{"slots":[{"panel":"stage","span":12}]}"#.utf8)
        XCTAssertTrue(LiveLayout.decodeSaved(saved).contains(.performance))
        for preset in LiveLayout.Preset.allCases { XCTAssertTrue(preset.layout.contains(.performance), "\(preset)") }
    }

    func testRoundTripAndTolerantDecoding() throws {
        var layout = LiveLayout.Preset.bigStage.layout
        layout.place(.scenes, .trailing, of: .stage)
        layout.setSpan(8, of: .stage)
        let data = try JSONEncoder().encode(layout)
        XCTAssertEqual(try JSONDecoder().decode(LiveLayout.self, from: data), layout)

        // A layout saved by a newer version: unknown panel, duplicate, missing and out-of-range spans.
        let json =
            #"{"slots":[{"panel":"midiMonitor","span":6},{"panel":"stage","span":99},{"panel":"stage","span":4},"#
            + #"{"panel":"tempo"},{"span":3},7,{"panel":"performance","span":12}],"extra":true}"#
        let newer = Data(json.utf8)
        let decoded = LiveLayout.decodeSaved(newer)
        XCTAssertEqual(
            decoded.slots, [.init(.track, span: 12), .init(.stage, span: 12), .init(.tempo, span: 12), .init(.performance, span: 12)])

        XCTAssertEqual(LiveLayout.decodeSaved(nil), .standard)
        XCTAssertEqual(LiveLayout.decodeSaved(Data("not json".utf8)), .standard)
    }

    /// The raw values are written to the preferences: renaming a case would reset saved layouts.
    func testStoredPanelNamesAreStable() {
        XCTAssertEqual(LivePanel.allCases.map(\.rawValue), ["tempo", "stage", "scenes", "customScenes", "performance", "laser", "track"])
    }

    /// The Laser panel is in no preset: it is shown from Layout mode, lands at the end at full width, can
    /// be hidden again, and is saved with the layout.
    func testLaserPanelStartsHiddenAndCanBeAdded() throws {
        for preset in LiveLayout.Preset.allCases { XCTAssertFalse(preset.layout.contains(.laser), "\(preset)") }
        XCTAssertTrue(LivePanel.laser.canHide)
        XCTAssertFalse(LivePanel.laser.fillsHeight)

        var layout = LiveLayout.standard
        layout.show(.laser)
        XCTAssertEqual(layout.visiblePanels.last, .laser)
        XCTAssertEqual(layout.span(of: .laser), LiveLayout.columns)
        XCTAssertTrue(layout.hiddenPanels.isEmpty)
        let data = try JSONEncoder().encode(layout)
        XCTAssertEqual(try JSONDecoder().decode(LiveLayout.self, from: data), layout)
        layout.hide(.laser)
        XCTAssertEqual(layout, .standard)
    }

    /// A layout saved before the Laser panel existed opens exactly as it was, with the new panel hidden,
    /// and is written back without it.
    func testLayoutsSavedBeforeTheLaserPanelStillDecode() throws {
        let old =
            #"{"slots":[{"panel":"stage","span":9},{"panel":"tempo","span":3},{"panel":"scenes","span":12},"#
            + #"{"panel":"customScenes","span":12},{"panel":"performance","span":12}]}"#
        let decoded = LiveLayout.decodeSaved(Data(old.utf8))
        XCTAssertEqual(decoded, LiveLayout.Preset.tempoRight.layout, "with the Track panel put on top, see below")
        XCTAssertEqual(decoded.hiddenPanels, [.laser])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let written = try XCTUnwrap(String(data: try encoder.encode(decoded), encoding: .utf8))
        XCTAssertFalse(written.contains("laser"))
        XCTAssertEqual(try JSONDecoder().decode(LiveLayout.self, from: Data(written.utf8)), decoded)

        // And one saved with the Laser panel, before the Track panel.
        let new = #"{"slots":[{"panel":"stage","span":12},{"panel":"laser","span":6},{"panel":"performance","span":6}]}"#
        XCTAssertEqual(LiveLayout.decodeSaved(Data(new.utf8)).visiblePanels, [.track, .stage, .laser, .performance])
    }

    /// The Track panel is first in every preset, at full width. A layout saved before it existed
    /// (no version) gets it at the top once; from then on a layout without it is one whose user hid
    /// it, and it stays hidden.
    func testTheTrackPanelIsAddedOnceToALayoutSavedBeforeIt() throws {
        for preset in LiveLayout.Preset.allCases {
            XCTAssertEqual(preset.layout.slots.first, .init(.track, span: 12), "\(preset)")
        }
        XCTAssertTrue(LivePanel.track.canHide)
        XCTAssertFalse(LivePanel.track.fillsHeight)

        let old = #"{"slots":[{"panel":"stage","span":12},{"panel":"laser","span":12},{"panel":"performance","span":12}]}"#
        let decoded = LiveLayout.decodeSaved(Data(old.utf8))
        XCTAssertEqual(decoded.visiblePanels, [.track, .stage, .laser, .performance])
        XCTAssertEqual(decoded.span(of: .track), 12)

        var hidden = decoded
        hidden.hide(.track)
        let data = try JSONEncoder().encode(hidden)
        let written = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(written["version"] as? Int, LiveLayout.currentVersion)
        XCTAssertEqual(LiveLayout.decodeSaved(data).visiblePanels, [.stage, .laser, .performance], "hidden by the user: it stays hidden")
        XCTAssertEqual(LiveLayout.decodeSaved(data), hidden)

        // What the window shows without rekordbox: the saved layout is not changed by it.
        XCTAssertEqual(decoded.hiding([.track]).visiblePanels, [.stage, .laser, .performance])
        XCTAssertTrue(decoded.contains(.track))
    }
}
