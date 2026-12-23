import XCTest
@testable import SidechainTempo

/// The rule that names every bar of a track Breakdown, Build or Drop from its low end and its mids.
final class RekordboxSectionsTests: XCTestCase {
    /// The first bar of a stretch of one part, 1-based as a DJ counts bars.
    private struct Span: Equatable, CustomStringConvertible {
        var bar: Int
        var part: TrackPart
        var description: String { "\(bar) \(part)" }
    }

    /// Parts collapsed into stretches: the first bar of each one and its part.
    private func spans(_ parts: [TrackPart]) -> [Span] {
        var result: [Span] = []
        for (index, part) in parts.enumerated() where result.last?.part != part {
            result.append(Span(bar: index + 1, part: part))
        }
        return result
    }

    /// The parts of a track whose whole sound moves together: the mids follow the low end, so the
    /// low end alone decides, as in the rule's first version.
    private func together(_ bass: [Double]) -> [TrackPart] { RekordboxSections.parts(low: bass, mid: bass) }

    /// The stretches the rule gives such a track.
    private func spans(bass: [Double]) -> [Span] { spans(together(bass)) }

    /// The bass of a track written as runs: `(10, 0), (8, 50)` is ten bars of 0 then eight of 50.
    private func bass(_ runs: (bars: Int, level: Double)...) -> [Double] {
        runs.flatMap { [Double](repeating: $0.level, count: $0.bars) }
    }

    private func expect(_ bass: [Double], _ expected: [(Int, TrackPart)], _ message: String = "", line: UInt = #line) {
        let parts = together(bass)
        XCTAssertEqual(parts.count, bass.count, message, line: line)
        XCTAssertEqual(spans(parts), expected.map { Span(bar: $0.0, part: $0.1) }, message, line: line)
    }

    // MARK: 1. Real tracks

    func testSixRealTracksGetTheirStretches() {
        XCTAssertEqual(RekordboxBassFixtures.all.count, 6)
        for track in RekordboxBassFixtures.all {
            XCTAssertEqual(track.mid.count, track.bass.count, track.name)
            let parts = RekordboxSections.parts(low: track.bass, mid: track.mid)
            XCTAssertEqual(parts.count, track.bass.count, track.name)
            XCTAssertEqual(spans(parts), track.spans.map { Span(bar: $0.bar, part: $0.part) }, track.name)
        }
    }

    // MARK: 2. Nothing to go on

    func testNoBarsAndNoBassAreBreakdown() {
        XCTAssertEqual(together([]), [])
        XCTAssertEqual(together(bass((40, 0))), [TrackPart](repeating: .breakdown, count: 40))
        XCTAssertEqual(together([0]), [.breakdown])
    }

    func testBassThatIsNegativeOrNotANumberCountsAsZero() {
        for odd in [-5.0, -.infinity, .infinity, .nan] {
            XCTAssertEqual(together(bass((12, odd))), [TrackPart](repeating: .breakdown, count: 12), "\(odd)")
        }
        // A track of two drops, the first with one bar of nothing inside it. Were a negative bass
        // counted as it is, the first drop's mean would fall under the second's and make it a lead-in.
        let clean = bass((12, 0), (3, 100), (1, 0), (3, 100), (12, 0), (16, 75), (12, 0))
        let expected: [(Int, TrackPart)] = [
            (1, .breakdown), (5, .build), (13, .drop), (20, .breakdown), (24, .build), (32, .drop), (48, .breakdown),
        ]
        expect(clean, expected)
        for odd in [-10_000.0, -.infinity, .infinity, .nan, -.nan] {
            var dirty = clean
            dirty[15] = odd
            expect(dirty, expected, "\(odd)")
        }
        // Mixed in among silence they are silence too.
        expect([.nan, -1, 0, .infinity] + bass((20, 50)), [(1, .build), (5, .drop)])
    }

    // MARK: 3–4. Too short, and all the same

    func testFewerBarsThanStartAStretchAreBreakdown() {
        XCTAssertEqual(together([40]), [.breakdown])
        XCTAssertEqual(together([40, 40]), [.breakdown, .breakdown])
        // Exactly as many as it takes is a stretch.
        XCTAssertEqual(together([40, 40, 40]), [.drop, .drop, .drop])
    }

    func testAConstantBassIsOneDrop() {
        // Every bar is as heavy as the heaviest: nothing tells a drop from the rest.
        XCTAssertEqual(together(bass((20, 30))), [TrackPart](repeating: .drop, count: 20))
    }

    // MARK: 5. Dips

    func testAShortDipStaysInTheDrop() {
        expect(
            bass((10, 0), (6, 50), (1, 0), (6, 50), (10, 0)), [(1, .breakdown), (3, .build), (11, .drop), (24, .breakdown)],
            "one bar")
        expect(
            bass((10, 0), (6, 50), (2, 0), (6, 50), (10, 0)), [(1, .breakdown), (3, .build), (11, .drop), (25, .breakdown)],
            "two bars")
    }

    func testThreeLightBarsEndTheDropAtTheFirstOfThem() {
        expect(bass((10, 0), (8, 50), (10, 0)), [(1, .breakdown), (3, .build), (11, .drop), (19, .breakdown)])
        // Exactly three, then the bass is back: the first drop ended at bar 17, and the three bars
        // are the build of the next one.
        expect(
            bass((10, 0), (6, 50), (3, 0), (6, 50), (10, 0)),
            [(1, .breakdown), (3, .build), (11, .drop), (17, .build), (20, .drop), (26, .breakdown)])
    }

    func testBarsThatAreNeitherHeavyNorLightDoNotEndADrop() {
        // 34 of 50 is under the 70 % that makes a bar heavy and over the 65 % that makes it light.
        expect(bass((10, 0), (6, 50), (5, 34), (6, 50), (10, 0)), [(1, .breakdown), (3, .build), (11, .drop), (28, .breakdown)])
        // One such bar among three low ones is enough to keep the drop going.
        expect(
            [Double](repeating: 0, count: 10) + bass((6, 50)) + [0, 34, 0] + bass((6, 50), (10, 0)),
            [(1, .breakdown), (3, .build), (11, .drop), (26, .breakdown)])
        // And they do not start one: three bars of 34 are no stretch, three of 35 (70 %) are.
        expect(bass((10, 0), (3, 34), (10, 0), (8, 50), (10, 0)), [(1, .breakdown), (16, .build), (24, .drop), (32, .breakdown)])
        expect(
            bass((10, 0), (3, 35), (10, 0), (8, 50), (10, 0)),
            [(1, .breakdown), (11, .build), (14, .breakdown), (16, .build), (24, .drop), (32, .breakdown)])
    }

    func testAtTheEndOfTheTrackFewerLightBarsEndTheDrop() {
        expect(bass((10, 0), (8, 50), (2, 0)), [(1, .breakdown), (3, .build), (11, .drop), (19, .breakdown)])
        expect(bass((10, 0), (8, 50), (1, 0)), [(1, .breakdown), (3, .build), (11, .drop), (19, .breakdown)])
        // A last bar that is not light keeps the dip before it in the drop.
        expect(bass((10, 0), (8, 50), (1, 0), (1, 50)), [(1, .breakdown), (3, .build), (11, .drop)])
    }

    // MARK: 6. The bar before the drop

    func testOneHeavyBarBeforeADipDoesNotStartTheDrop() {
        expect(bass((10, 0), (1, 50), (1, 0), (12, 50), (10, 0)), [(1, .breakdown), (5, .build), (13, .drop), (25, .breakdown)])
        expect(bass((10, 0), (2, 50), (1, 0), (12, 50), (10, 0)), [(1, .breakdown), (6, .build), (14, .drop), (26, .breakdown)])
    }

    // MARK: 7. A lead-in

    func testALighterStretchIsBuildWhicheverComesFirst() {
        // 75 is heavy against a top of 100 and under 85 % of the other stretch's mean.
        expect(
            bass((12, 0), (16, 100), (12, 0), (16, 75), (12, 0)),
            [(1, .breakdown), (5, .build), (13, .drop), (29, .breakdown), (41, .build), (57, .breakdown)])
        // The other way round the lead-in has no build of its own before it; the drop has its eight.
        expect(
            bass((12, 0), (16, 75), (12, 0), (16, 100), (12, 0)),
            [(1, .breakdown), (13, .build), (29, .breakdown), (33, .build), (41, .drop), (57, .breakdown)])
    }

    func testAStretchFromEightyFivePercentOfTheHeaviestIsADrop() {
        // 86 and 84, one either side of the line: at exactly 85 the answer would hang on rounding.
        expect(
            bass((12, 0), (16, 100), (12, 0), (16, 86), (12, 0)),
            [(1, .breakdown), (5, .build), (13, .drop), (29, .breakdown), (33, .build), (41, .drop), (57, .breakdown)])
        expect(
            bass((12, 0), (16, 100), (12, 0), (16, 84), (12, 0)),
            [(1, .breakdown), (5, .build), (13, .drop), (29, .breakdown), (41, .build), (57, .breakdown)])
    }

    // MARK: 8–9. The build before a drop

    func testADropNearTheStartMakesEveryEarlierBarBuild() {
        expect(bass((3, 0), (20, 50)), [(1, .build), (4, .drop)])
        expect(bass((8, 0), (20, 50)), [(1, .build), (9, .drop)])
        expect(bass((9, 0), (20, 50)), [(1, .breakdown), (2, .build), (10, .drop)])
        // A drop from the first bar has nothing before it.
        expect(bass((20, 50), (3, 0)), [(1, .drop), (21, .breakdown)])
    }

    func testTheBarsBetweenTwoCloseDropsAreBuild() {
        let levels = bass((10, 0), (8, 50), (4, 0), (8, 50), (10, 0))
        expect(levels, [(1, .breakdown), (3, .build), (11, .drop), (19, .build), (23, .drop), (31, .breakdown)])
        let parts = together(levels)
        // The second drop's build stops at the first drop: all eight of its bars are still Drop.
        XCTAssertEqual(Array(parts[10..<18]), [TrackPart](repeating: .drop, count: 8))
    }

    // MARK: 10. A map

    func testApplyWritesThePartOfEveryBarAndNothingElse() {
        let levels = bass((3, 0), (20, 50), (6, 0))
        // One beat before the first bar and one after the last.
        let beats = (0..<(levels.count * 4 + 2)).map {
            RekordboxBeat(numberInBar: ($0 + 3) % 4 + 1, bpm: 150, timeMs: 30 + Double($0) * 400)
        }
        // Every bar starts out as a Drop, so that a Breakdown is written too.
        let bars = levels.enumerated().map { index, level in
            RekordboxBar(
                firstBeat: 1 + index * 4, startMs: beats[1 + index * 4].timeMs, endMs: beats[5 + index * 4].timeMs, bass: level,
                mid: level, part: .drop)
        }
        let before = RekordboxTrackMap(beats: beats, bars: bars)
        var map = before
        RekordboxSections.apply(to: &map)

        XCTAssertEqual(map.bars.map(\.part), together(levels))
        let expected = [Span(bar: 1, part: .build), Span(bar: 4, part: .drop), Span(bar: 24, part: .breakdown)]
        XCTAssertEqual(spans(map.bars.map(\.part)), expected)
        XCTAssertEqual(map.beats, before.beats)
        XCTAssertEqual(map.bars.count, before.bars.count)
        XCTAssertEqual(map.bars.map(\.firstBeat), before.bars.map(\.firstBeat))
        XCTAssertEqual(map.bars.map(\.startMs), before.bars.map(\.startMs))
        XCTAssertEqual(map.bars.map(\.endMs), before.bars.map(\.endMs))
        XCTAssertEqual(map.bars.map(\.bass), before.bars.map(\.bass))

        // Applying again changes nothing.
        let once = map
        RekordboxSections.apply(to: &map)
        XCTAssertEqual(map, once)
    }

    func testApplyLeavesAMapWithoutBarsAlone() {
        let beatsOnly = RekordboxTrackMap(beats: [RekordboxBeat(numberInBar: 2, bpm: 140, timeMs: 12)], bars: [])
        var map = beatsOnly
        RekordboxSections.apply(to: &map)
        XCTAssertEqual(map, beatsOnly)

        var empty = RekordboxTrackMap(beats: [], bars: [])
        RekordboxSections.apply(to: &empty)
        XCTAssertEqual(empty, RekordboxTrackMap(beats: [], bars: []))
    }

    // MARK: 12. Low end and mids together

    /// A fakeout: the low end stays (a rumble, a rising sub) while everything else stops, for four
    /// bars before the drop. It is Build, and the Drop starts where the mids come back.
    func testAFakeoutWithLowEndButNoMidsIsNotADrop() {
        let low = bass((16, 10), (4, 70), (16, 50), (12, 5))
        let mid = bass((16, 60), (4, 20), (16, 90), (12, 10))
        let parts = RekordboxSections.parts(low: low, mid: mid)
        XCTAssertEqual(
            spans(parts),
            [Span(bar: 1, part: .breakdown), Span(bar: 13, part: .build), Span(bar: 21, part: .drop), Span(bar: 37, part: .breakdown)])
        // The low end alone would have started the drop at the fakeout.
        XCTAssertEqual(spans(together(low)).first { $0.part == .drop }?.bar, 17)
    }

    /// The same four bars in the middle of a drop end it and start the next one after them.
    func testAFakeoutInsideADropSplitsIt() {
        let low = bass((8, 5), (12, 50), (4, 70), (12, 50), (8, 5))
        let mid = bass((8, 10), (12, 90), (4, 20), (12, 90), (8, 10))
        let expected = [
            Span(bar: 1, part: .build), Span(bar: 9, part: .drop), Span(bar: 21, part: .build), Span(bar: 25, part: .drop),
            Span(bar: 37, part: .breakdown),
        ]
        XCTAssertEqual(spans(RekordboxSections.parts(low: low, mid: mid)), expected)
        // A gap in the mids of two bars is a dip, not an end.
        let dip = bass((8, 10), (12, 90), (2, 20), (14, 90), (8, 10))
        XCTAssertEqual(spans(RekordboxSections.parts(low: low, mid: dip)).filter { $0.part == .drop }.map(\.bar), [9])
    }

    /// Mids without a low end (a lead playing alone) are no drop either.
    func testMidsWithoutLowEndAreNotADrop() {
        let low = bass((8, 5), (16, 20), (16, 50), (8, 5))
        let mid = bass((8, 10), (16, 95), (16, 90), (8, 10))
        let expected = [
            Span(bar: 1, part: .breakdown), Span(bar: 17, part: .build), Span(bar: 25, part: .drop), Span(bar: 41, part: .breakdown),
        ]
        XCTAssertEqual(spans(RekordboxSections.parts(low: low, mid: mid)), expected)
    }

    /// A drop whose mids are only half of the track's strongest still counts: half is the line.
    func testTheMidsNeedHalfOfTheirTop() {
        func drops(mid level: Double) -> [Int] {
            let low = bass((8, 5), (16, 60), (16, 60), (8, 5))
            let mid = bass((8, 10), (16, level), (16, 100), (8, 10))
            return spans(RekordboxSections.parts(low: low, mid: mid)).filter { $0.part == .drop }.map(\.bar)
        }
        XCTAssertEqual(drops(mid: 50), [9], "one drop from the first heavy bar")
        XCTAssertEqual(drops(mid: 49), [25], "just under half: the first sixteen bars are a build")
    }

    func testATrackWithoutMidsIsBreakdown() {
        let low = bass((8, 5), (16, 60), (8, 5))
        XCTAssertEqual(RekordboxSections.parts(low: low, mid: []), [TrackPart](repeating: .breakdown, count: 32))
        XCTAssertEqual(RekordboxSections.parts(low: low, mid: bass((32, 0))), [TrackPart](repeating: .breakdown, count: 32))
        XCTAssertEqual(RekordboxSections.parts(low: low, mid: bass((32, .nan))), [TrackPart](repeating: .breakdown, count: 32))
        // Fewer mids than bars: the bars without one count as having none.
        let some = RekordboxSections.parts(low: low, mid: bass((16, 80)))
        XCTAssertEqual(some.count, 32)
        XCTAssertFalse(some[16...].contains(.drop))
    }

    // MARK: 13. The lines the user moves

    func testTheStandardSettingsAreTheTunedShares() {
        let standard = RekordboxSections.Settings.standard
        XCTAssertEqual(standard.lowShare, 0.70)
        XCTAssertEqual(standard.midShare, 0.50)
        XCTAssertEqual(standard.leaveLowShare, RekordboxSections.leaveLowShare, accuracy: 1e-9)
        XCTAssertEqual(standard.leaveMidShare, RekordboxSections.leaveMidShare, accuracy: 1e-9)
        // Left out, the settings are the standard ones: every fixture reads as before.
        for track in RekordboxBassFixtures.all {
            XCTAssertEqual(
                RekordboxSections.parts(low: track.bass, mid: track.mid, settings: .standard),
                RekordboxSections.parts(low: track.bass, mid: track.mid), track.name)
        }
    }

    func testSettingsStayInRangeOnTheirSteps() {
        typealias Settings = RekordboxSections.Settings
        XCTAssertEqual(Settings(lowShare: 0.83, midShare: 0.52), Settings(lowShare: 0.85, midShare: 0.50), "to the nearest twentieth")
        XCTAssertEqual(Settings(lowShare: 9, midShare: -3), Settings(lowShare: 1.20, midShare: 0.20))
        XCTAssertEqual(Settings(lowShare: .nan, midShare: .infinity), .standard, "what is not a number is the standard value")
        XCTAssertEqual(Settings(lowShare: 0.9, midShare: 0.7).leaveLowShare, 0.85, accuracy: 1e-9)
        XCTAssertEqual(Settings(lowShare: 0.9, midShare: 0.7).leaveMidShare, 0.65, accuracy: 1e-9)
        XCTAssertEqual(Settings.range, 0.20...1.20)
        XCTAssertEqual(Settings.step, 0.05)
    }

    func testSettingsAreSavedAsBassAndMidsAndReadTolerantly() throws {
        typealias Settings = RekordboxSections.Settings
        let strict = Settings(lowShare: 0.9, midShare: 0.75)
        let data = try JSONEncoder().encode(strict)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Double])
        XCTAssertEqual(object, ["bass": 0.9, "mids": 0.75])
        XCTAssertEqual(try JSONDecoder().decode(Settings.self, from: data), strict)
        func decode(_ json: String) throws -> Settings { try JSONDecoder().decode(Settings.self, from: Data(json.utf8)) }
        XCTAssertEqual(try decode("{}"), .standard)
        XCTAssertEqual(try decode(#"{"bass": 0.8}"#), Settings(lowShare: 0.8, midShare: 0.5))
        XCTAssertEqual(try decode(#"{"bass": "loud", "mids": 0.6, "other": 1}"#), Settings(lowShare: 0.7, midShare: 0.6))
        XCTAssertEqual(try decode(#"{"bass": 55, "mids": 0}"#), Settings(lowShare: 1.2, midShare: 0.2), "out of range is limited")
    }

    /// Raising a line makes the rule stricter: fewer bars count, so a drop starts later, splits, or
    /// is no drop at all. A too busy build can be kept out of the Drop that way.
    func testStricterLinesGiveFewerDropBars() {
        func dropBars(_ track: RekordboxBassFixtures.Track, _ settings: RekordboxSections.Settings) -> Int {
            RekordboxSections.parts(low: track.bass, mid: track.mid, settings: settings).filter { $0 == .drop }.count
        }
        for track in RekordboxBassFixtures.all {
            let standard = dropBars(track, .standard)
            let strict = dropBars(track, RekordboxSections.Settings(lowShare: 1.0, midShare: 0.9))
            let loose = dropBars(track, RekordboxSections.Settings(lowShare: 0.4, midShare: 0.3))
            XCTAssertLessThan(strict, standard, track.name)
            XCTAssertGreaterThanOrEqual(loose, standard, track.name)
            XCTAssertGreaterThan(standard, 0, track.name)
        }
        // A build that is heavy but not the heaviest: with the standard lines it is part of the
        // drop; with the bass line raised above it, the drop starts where the real one does.
        let low = bass((8, 5), (8, 75), (16, 100), (8, 5))
        let mid = bass((8, 10), (8, 90), (16, 90), (8, 10))
        let standard = spans(RekordboxSections.parts(low: low, mid: mid)).first { $0.part == .drop }?.bar
        let raised = RekordboxSections.parts(low: low, mid: mid, settings: RekordboxSections.Settings(lowShare: 0.9, midShare: 0.5))
        XCTAssertEqual(standard, 9)
        XCTAssertEqual(spans(raised).first { $0.part == .drop }?.bar, 17)
        XCTAssertEqual(spans(raised).first { $0.part == .build }?.bar, 9, "the busy build is Build")
    }

    func testTheTopOfEachBandIsWhatTheLinesAreSharesOf() {
        let low = bass((85, 10), (15, 60))
        let mid = bass((50, 30), (50, 90))
        let tops = RekordboxSections.tops(low: low, mid: mid)
        XCTAssertEqual(tops.low, 10, "84 of 99 of the way up is still in the quiet bars")
        XCTAssertEqual(tops.mid, 90)
        XCTAssertEqual(RekordboxSections.tops(low: bass((84, 10), (16, 60)), mid: mid).low, 60)
        XCTAssertEqual(RekordboxSections.tops(low: [], mid: []).low, 0)
        XCTAssertEqual(RekordboxSections.tops(low: [5, .nan, -3], mid: [7]).mid, 0, "missing mids count as none")
        let track = RekordboxBassFixtures.banga
        XCTAssertEqual(RekordboxSections.tops(low: track.bass, mid: track.mid).low, 46.7, accuracy: 0.05)
    }

    func testApplyUsesTheSettingsItIsGiven() {
        let levels = bass((4, 5), (8, 75), (16, 100), (4, 5))
        let bars = levels.enumerated().map { index, level in
            RekordboxBar(firstBeat: index * 4, startMs: Double(index) * 2000, endMs: Double(index + 1) * 2000, bass: level, mid: 80)
        }
        var map = RekordboxTrackMap(beats: [], bars: bars)
        RekordboxSections.apply(to: &map, settings: RekordboxSections.Settings(lowShare: 0.9, midShare: 0.5))
        XCTAssertEqual(spans(map.bars.map(\.part)).first { $0.part == .drop }?.bar, 13)
        RekordboxSections.apply(to: &map)
        XCTAssertEqual(spans(map.bars.map(\.part)).first { $0.part == .drop }?.bar, 5, "named again with other settings")
    }

    // MARK: 11. The numbers

    func testTheConstantsAreTheTunedOnes() {
        // Tuned against real drop times. A change here is a decision, not a side effect.
        XCTAssertEqual(RekordboxSections.heavyPercentile, 0.85)
        XCTAssertEqual(RekordboxSections.enterLowShare, 0.70)
        XCTAssertEqual(RekordboxSections.enterMidShare, 0.50)
        XCTAssertEqual(RekordboxSections.enterBars, 3)
        XCTAssertEqual(RekordboxSections.leaveLowShare, 0.65)
        XCTAssertEqual(RekordboxSections.leaveMidShare, 0.45)
        XCTAssertEqual(RekordboxSections.leaveBars, 3)
        XCTAssertEqual(RekordboxSections.dropShare, 0.85)
        XCTAssertEqual(RekordboxSections.buildBars, 8)
    }
}
