import XCTest
import RaysTempo
@testable import RaysEngine

/// What the Track card draws (`TrackPicture`): the columns of the waveform with their part, how far
/// the track has played, and the words for what comes next. Every waveform here is made in the test.
final class TrackPictureTests: XCTestCase {
    /// A waveform at ten columns a second; bands that are left out are silent.
    private func waveform(low: [UInt8], mid: [UInt8]? = nil, high: [UInt8]? = nil, perSecond: Double = 10) -> RekordboxWaveform {
        let silent = [UInt8](repeating: 0, count: low.count)
        return RekordboxWaveform(low: low, mid: mid ?? silent, high: high ?? silent, columnsPerSecond: perSecond)
    }

    /// Bars one after the other from `startMs`, each `lengthMs` long.
    private func bars(_ parts: [TrackPart], lengthMs: Double = 2000, startMs: Double = 0) -> [RekordboxBar] {
        parts.enumerated().map { index, part in
            let start = startMs + Double(index) * lengthMs
            return RekordboxBar(firstBeat: index * 4, startMs: start, endMs: start + lengthMs, bass: 0, part: part)
        }
    }

    private func info(bars: Int?, next: TrackPart?) -> RekordboxStatus.Info {
        RekordboxStatus.Info(
            title: "STRANGERS", artist: "ALLEYCVT", bpm: 145, playing: true, bar: 49, beatInBar: 1, part: .breakdown, barsToNextPart: bars,
            nextPart: next)
    }

    // MARK: - Columns

    func testALevelIsAShareOfTheTracksLoudestColumn() {
        let picture = TrackPicture.columns(waveform: waveform(low: [50, 100, 25, 0]), bars: [], count: 4)
        XCTAssertEqual(picture.map(\.level), [0.5, 1, 0.25, 0])
        XCTAssertEqual(picture.map(\.part), [.breakdown, .breakdown, .breakdown, .breakdown])
        // The loudest there is counts as full height, however quiet the track.
        XCTAssertEqual(TrackPicture.columns(waveform: waveform(low: [2, 4, 1, 0]), bars: [], count: 4).map(\.level), [0.5, 1, 0.25, 0])
        XCTAssertEqual(TrackPicture.columns(waveform: waveform(low: [255, 51]), bars: [], count: 2).map(\.level), [1, 0.2])
    }

    func testTheLoudestBandOfAColumnIsItsLevel() {
        let three = waveform(low: [10, 0, 0, 5], mid: [0, 20, 0, 5], high: [0, 0, 40, 5])
        XCTAssertEqual(TrackPicture.columns(waveform: three, bars: [], count: 4).map(\.level), [0.25, 0.5, 1, 0.125])
        // The track's loudest column may be in any band.
        XCTAssertEqual(TrackPicture.columns(waveform: waveform(low: [10, 20], mid: [200, 0]), bars: [], count: 2).map(\.level), [1, 0.1])
    }

    func testAColumnIsTheLoudestOfTheWaveformColumnsItCovers() {
        let eight = waveform(low: [10, 40, 0, 0, 80, 20, 5, 100])
        XCTAssertEqual(TrackPicture.columns(waveform: eight, bars: [], count: 4).map(\.level), [0.4, 0, 0.8, 1])
        XCTAssertEqual(TrackPicture.columns(waveform: eight, bars: [], count: 2).map(\.level), [0.4, 1])
        XCTAssertEqual(TrackPicture.columns(waveform: eight, bars: [], count: 1).map(\.level), [1])
        // A count that does not divide the waveform: every waveform column is in exactly one column.
        XCTAssertEqual(TrackPicture.columns(waveform: eight, bars: [], count: 3).map(\.level), [0.4, 0.8, 1])
        XCTAssertEqual(TrackPicture.columns(waveform: eight, bars: [], count: 5).map(\.level), [0.1, 0.4, 0, 0.8, 1])
    }

    func testACountLargerThanTheWaveformRepeatsItsColumns() {
        let two = waveform(low: [50, 100])
        XCTAssertEqual(TrackPicture.columns(waveform: two, bars: [], count: 5).map(\.level), [0.5, 0.5, 0.5, 1, 1])
        XCTAssertEqual(TrackPicture.columns(waveform: two, bars: [], count: 4).map(\.level), [0.5, 0.5, 1, 1])
        XCTAssertEqual(TrackPicture.columns(waveform: waveform(low: [7]), bars: [], count: 3).map(\.level), [1, 1, 1])
        XCTAssertEqual(TrackPicture.columns(waveform: two, bars: [], count: 10_000).count, 10_000)
    }

    func testThePartOfAColumnIsThePartOfTheBarAtItsMiddle() {
        // Six seconds; three bars of two seconds.
        let sixSeconds = waveform(low: [UInt8](repeating: 9, count: 60))
        let named = bars([.breakdown, .build, .drop])
        let six = TrackPicture.columns(waveform: sixSeconds, bars: named, count: 6)
        XCTAssertEqual(six.map(\.part), [.breakdown, .breakdown, .build, .build, .drop, .drop])
        XCTAssertEqual(six.map(\.level), [Double](repeating: 1, count: 6))
        // Middles at 1000, 3000 and 5000 ms.
        XCTAssertEqual(TrackPicture.columns(waveform: sixSeconds, bars: named, count: 3).map(\.part), [.breakdown, .build, .drop])
        // A middle on the line between two bars belongs to the bar that starts there: 2000 ms of 0, 2000, 4000.
        XCTAssertEqual(
            TrackPicture.columns(waveform: waveform(low: [UInt8](repeating: 9, count: 40)), bars: named, count: 1).map(\.part), [.build])
        // Another naming of the same bars gives other parts for the same levels.
        let renamed = TrackPicture.columns(waveform: sixSeconds, bars: bars([.drop, .drop, .breakdown]), count: 3)
        XCTAssertEqual(renamed.map(\.part), [.drop, .drop, .breakdown])
    }

    func testBeforeTheFirstBarAndAfterTheLastOneIsBreakdown() {
        // Ten seconds; two bars of Drop from 2000 to 6000 ms.
        let tenSeconds = waveform(low: [UInt8](repeating: 9, count: 100))
        let drop = bars([.drop, .drop], startMs: 2000)
        let picture = TrackPicture.columns(waveform: tenSeconds, bars: drop, count: 10)
        XCTAssertEqual(
            picture.map(\.part), [.breakdown, .breakdown, .drop, .drop, .drop, .drop, .breakdown, .breakdown, .breakdown, .breakdown])
        // Without bars every column is Breakdown.
        XCTAssertEqual(Set(TrackPicture.columns(waveform: tenSeconds, bars: [], count: 10).map(\.part)), [.breakdown])
        // Bars with times that are not numbers (never out of a file) do not trap.
        let odd = [
            RekordboxBar(firstBeat: 0, startMs: .nan, endMs: .nan, bass: 0, part: .drop),
            RekordboxBar(firstBeat: 4, startMs: .infinity, endMs: .infinity, bass: 0, part: .drop),
        ]
        XCTAssertEqual(TrackPicture.columns(waveform: tenSeconds, bars: odd, count: 4).count, 4)
    }

    func testNoColumnsWithoutACountOrAWaveform() {
        let some = waveform(low: [1, 2, 3])
        XCTAssertEqual(TrackPicture.columns(waveform: some, bars: [], count: 0), [])
        XCTAssertEqual(TrackPicture.columns(waveform: some, bars: [], count: -5), [])
        XCTAssertEqual(TrackPicture.columns(waveform: nil, bars: bars([.drop]), count: 100), [])
        XCTAssertEqual(TrackPicture.columns(waveform: waveform(low: []), bars: bars([.drop]), count: 100), [])
    }

    func testASilentTrackHasColumnsOfNoHeight() {
        let silent = waveform(low: [UInt8](repeating: 0, count: 40))
        let picture = TrackPicture.columns(waveform: silent, bars: bars([.build, .drop]), count: 4)
        XCTAssertEqual(picture.map(\.level), [0, 0, 0, 0])
        XCTAssertEqual(picture.map(\.part), [.build, .build, .drop, .drop])
    }

    func testBandsOfDifferentLengthsDoNotTrap() {
        // Never out of the parser, which fills the three alike: the low band says how long the track is.
        let uneven = RekordboxWaveform(low: [10, 20, 30, 40], mid: [80], high: [], columnsPerSecond: 10)
        XCTAssertEqual(TrackPicture.columns(waveform: uneven, bars: [], count: 4).map(\.level), [1, 0.25, 0.375, 0.5])
        let lowOnlyShort = RekordboxWaveform(low: [10], mid: [80, 90, 100], high: [1, 2, 3], columnsPerSecond: 10)
        XCTAssertEqual(TrackPicture.columns(waveform: lowOnlyShort, bars: [], count: 2).map(\.level), [1, 1])
        // A rate that is no rate: the levels are still drawn, and nothing is known about the time.
        let noRate = RekordboxWaveform(low: [10, 20], mid: [0, 0], high: [0, 0], columnsPerSecond: 0)
        XCTAssertEqual(TrackPicture.columns(waveform: noRate, bars: bars([.drop]), count: 2).map(\.level), [0.5, 1])
    }

    // MARK: - A track without a waveform

    func testWithoutAWaveformTheBarsAreDrawnAsAStrip() {
        // Three bars of two seconds: six seconds across.
        let named = bars([.breakdown, .build, .drop])
        let strip = TrackPicture.strip(bars: named, count: 6)
        XCTAssertEqual(strip.map(\.part), [.breakdown, .breakdown, .build, .build, .drop, .drop])
        XCTAssertEqual(strip.map(\.level), [Double](repeating: 0.5, count: 6))
        XCTAssertEqual(TrackPicture.strip(bars: named, count: 3).map(\.part), [.breakdown, .build, .drop])
        // The strip starts with the track, not with its first bar.
        let late = TrackPicture.strip(bars: bars([.drop], startMs: 2000), count: 4)
        XCTAssertEqual(late.map(\.part), [.breakdown, .breakdown, .drop, .drop])
        XCTAssertEqual(TrackPicture.strip(bars: [], count: 6), [])
        XCTAssertEqual(TrackPicture.strip(bars: named, count: 0), [])
        XCTAssertEqual(TrackPicture.strip(bars: named, count: -1), [])
        let endless = [RekordboxBar(firstBeat: 0, startMs: 0, endMs: .infinity, bass: 0, part: .drop)]
        XCTAssertEqual(TrackPicture.strip(bars: endless, count: 6), [], "no length, no strip")
    }

    // MARK: - Progress

    func testProgressIsTheShareOfTheTrackThatHasPlayed() {
        XCTAssertEqual(TrackPicture.progress(positionMs: 0, durationMs: 200_000), 0)
        XCTAssertEqual(TrackPicture.progress(positionMs: 50_000, durationMs: 200_000), 0.25)
        XCTAssertEqual(TrackPicture.progress(positionMs: 200_000, durationMs: 200_000), 1)
        // Before the start (a deck cued ahead of the track) and past the end.
        XCTAssertEqual(TrackPicture.progress(positionMs: -3000, durationMs: 200_000), 0)
        XCTAssertEqual(TrackPicture.progress(positionMs: 900_000, durationMs: 200_000), 1)
        XCTAssertNil(TrackPicture.progress(positionMs: nil, durationMs: 200_000))
        XCTAssertNil(TrackPicture.progress(positionMs: .nan, durationMs: 200_000))
        XCTAssertNil(TrackPicture.progress(positionMs: .infinity, durationMs: 200_000))
        XCTAssertNil(TrackPicture.progress(positionMs: 1000, durationMs: 0))
        XCTAssertNil(TrackPicture.progress(positionMs: 1000, durationMs: -5))
        XCTAssertNil(TrackPicture.progress(positionMs: 1000, durationMs: .nan))
        XCTAssertNil(TrackPicture.progress(positionMs: 1000, durationMs: .infinity))
    }

    func testTheDurationIsTheWaveformsOrTheEndOfTheLastBar() {
        let named = bars([.breakdown, .build, .drop])
        XCTAssertEqual(TrackPicture.durationMs(waveform: waveform(low: [UInt8](repeating: 1, count: 80)), bars: named), 8000)
        XCTAssertEqual(TrackPicture.durationMs(waveform: nil, bars: named), 6000)
        XCTAssertEqual(TrackPicture.durationMs(waveform: waveform(low: []), bars: named), 6000, "an empty waveform has no length")
        XCTAssertEqual(TrackPicture.durationMs(waveform: nil, bars: []), 0)
        let endless = [RekordboxBar(firstBeat: 0, startMs: 0, endMs: .infinity, bass: 0)]
        XCTAssertEqual(TrackPicture.durationMs(waveform: nil, bars: endless), 0)
        XCTAssertEqual(TrackPicture.durationMs(waveform: nil, bars: [RekordboxBar(firstBeat: 0, startMs: 0, endMs: .nan, bass: 0)]), 0)
    }

    func testThePlayheadIsDrawnAgainWhenItHasMovedHalfAPoint() {
        // Five minutes across 1000 points: a point every 0.3 s.
        XCTAssertEqual(TrackPicture.playheadInterval(durationMs: 300_000, width: 1000), 0.15, accuracy: 1e-9)
        // A short track on a wide card: never more often than thirty times a second.
        XCTAssertEqual(TrackPicture.playheadInterval(durationMs: 10_000, width: 2000), 1.0 / 30, accuracy: 1e-9)
        // A long track on a narrow card: never less often than four times a second.
        XCTAssertEqual(TrackPicture.playheadInterval(durationMs: 3_600_000, width: 300), 0.25, accuracy: 1e-9)
        let unknown: [(Double, Double)] = [(0, 1000), (300_000, 0), (-1, 1000), (.nan, 1000), (300_000, .nan), (.infinity, 1000)]
        for (duration, width) in unknown {
            XCTAssertEqual(TrackPicture.playheadInterval(durationMs: duration, width: width), 0.25, "\(duration) \(width)")
        }
    }

    // MARK: - Without a track to draw

    func testOneLineSaysWhyThereIsNoTrackToDraw() {
        XCTAssertNil(TrackPicture.message(.following(info(bars: 8, next: .drop))), "a track is drawn, not described")
        XCTAssertEqual(
            TrackPicture.message(.off), "Shows the track rekordbox plays. Choose rekordbox as the beat source in Setup › Controller.")
        // Every other status in the words Setup uses for it.
        let statuses: [RekordboxStatus] = [
            .notRunning, .unknownVersion("7.3.0.0379"), .notReadable, .noTrack, .noAnalysis(title: "STRANGERS"), .noAnalysis(title: ""),
        ]
        for status in statuses {
            XCTAssertEqual(TrackPicture.message(status), RekordboxWording.detail(status), "\(status)")
        }
        XCTAssertEqual(TrackPicture.message(.noTrack), "No track on the master deck.")
    }

    // MARK: - The card and the listener (`RaysApp` has no test target: read from the sources)

    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func source(_ path: String) throws -> String {
        try String(contentsOf: Self.root.appendingPathComponent(path), encoding: .utf8)
    }

    /// rekordbox is read thirty times a second. The position changes with every reading, so it
    /// must not be published: only the playhead asks for it, on its own clock, and the waveform is
    /// skipped by SwiftUI while the track, the bars and the size are the same.
    func testOnlyThePlayheadFollowsThePosition() throws {
        let listener = try source("Sources/RaysApp/Services/RekordboxListener.swift")
        XCTAssertTrue(listener.contains("    @Published private(set) var waveform: RekordboxWaveform?\n"))
        XCTAssertTrue(listener.contains("\n    private(set) var positionMs: Double?\n"), "a plain value, not a published one")
        XCTAssertFalse(listener.contains("@Published private(set) var positionMs"))
        XCTAssertFalse(listener.contains("@Published var positionMs"))
        XCTAssertTrue(listener.contains("positionMs = deck?.positionMs"))
        XCTAssertTrue(listener.contains("if waveform != named.waveform { waveform = named.waveform }"), "assigned only when it changes")
        XCTAssertEqual(listener.components(separatedBy: "if waveform != nil { waveform = nil }").count - 1, 3)

        let card = try source("Sources/RaysApp/Live/TrackPanel.swift")
        XCTAssertTrue(card.contains("private struct TrackWaveform: View, Equatable {"))
        XCTAssertTrue(card.contains("TrackWaveform(waveform: waveform, bars: bars, size: geometry.size).equatable()"))
        XCTAssertTrue(card.contains("TimelineView(.animation(minimumInterval: interval, paused: !playing))"))
        XCTAssertTrue(card.contains("TrackPicture.playheadInterval(durationMs: durationMs, width: Double(width))"))
        XCTAssertEqual(card.components(separatedBy: "TimelineView(").count - 1, 1, "one clock, the playhead's")
        XCTAssertEqual(card.components(separatedBy: "position()").count - 1, 1, "asked for in one place, the playhead")
        XCTAssertTrue(card.contains("position: { listener.positionMs }"))
    }

    /// The card's texts and its colours: the words of `TrackPicture` and `RekordboxWording`, the
    /// three colours of the strip in Setup.
    func testTheCardShowsItsTextsInTheStripsColours() throws {
        let card = try source("Sources/RaysApp/Live/TrackPanel.swift")
        for piece in [
            #"SectionLabel("Track")"#, "TrackPicture.message(status)", "TrackPicture.next(info)", #"String(localized: "%.1f BPM")"#,
            "RekordboxWording.label(part)", #".accessibilityLabel("Track")"#, ".accessibilityValue(RekordboxWording.detail(status))",
            "TrackPicture.columns(waveform: waveform, bars: bars, count: count)", "TrackPicture.strip(bars: bars, count: count)",
            "TrackPicture.progress(positionMs: position(), durationMs: durationMs)",
        ] {
            XCTAssertTrue(card.contains(piece), "no longer in the card: \(piece)")
        }
        XCTAssertEqual(card.components(separatedBy: "RekordboxStripBand.color(part)").count - 1, 2, "the chip and the columns")
        XCTAssertTrue(try source("Sources/RaysEngine/TrackPicture.swift").contains(#"String(localized: "\(name) in 1 bar")"#))
    }

    // MARK: - What comes next

    func testWhatComesNextInTheSingularAndThePlural() {
        XCTAssertEqual(TrackPicture.next(info(bars: 8, next: .drop)), "Drop in 8 bars")
        XCTAssertEqual(TrackPicture.next(info(bars: 1, next: .build)), "Build in 1 bar")
        XCTAssertEqual(TrackPicture.next(info(bars: 16, next: .breakdown)), "Breakdown in 16 bars")
        XCTAssertEqual(TrackPicture.next(info(bars: 2, next: .drop)), "Drop in 2 bars")
        // The same words as the line in Setup ends with.
        let status = RekordboxStatus.following(info(bars: 8, next: .drop))
        XCTAssertTrue(RekordboxWording.detail(status).hasSuffix(" · " + (TrackPicture.next(info(bars: 8, next: .drop)) ?? "?")))
    }

    func testNothingComesNextWhenThePartStaysOrIsNotKnown() {
        XCTAssertNil(TrackPicture.next(info(bars: nil, next: nil)))
        XCTAssertNil(TrackPicture.next(info(bars: 8, next: nil)))
        XCTAssertNil(TrackPicture.next(info(bars: nil, next: .drop)))
        XCTAssertNil(TrackPicture.next(info(bars: 0, next: .drop)))
        XCTAssertNil(TrackPicture.next(info(bars: -1, next: .drop)))
    }
}
