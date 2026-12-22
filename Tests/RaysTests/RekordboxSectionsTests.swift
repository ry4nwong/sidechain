import XCTest
@testable import RaysTempo

/// The rule that names every bar of a track Breakdown, Build or Drop from its bass.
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

    /// The stretches the rule gives a track.
    private func spans(bass: [Double]) -> [Span] { spans(RekordboxSections.parts(bass: bass)) }

    /// The bass of a track written as runs: `(10, 0), (8, 50)` is ten bars of 0 then eight of 50.
    private func bass(_ runs: (bars: Int, level: Double)...) -> [Double] {
        runs.flatMap { [Double](repeating: $0.level, count: $0.bars) }
    }

    private func expect(_ bass: [Double], _ expected: [(Int, TrackPart)], _ message: String = "", line: UInt = #line) {
        let parts = RekordboxSections.parts(bass: bass)
        XCTAssertEqual(parts.count, bass.count, message, line: line)
        XCTAssertEqual(spans(parts), expected.map { Span(bar: $0.0, part: $0.1) }, message, line: line)
    }

    // MARK: 1. Real tracks

    func testFiveRealTracksGetTheirStretches() {
        XCTAssertEqual(RekordboxBassFixtures.all.count, 5)
        for track in RekordboxBassFixtures.all {
            let parts = RekordboxSections.parts(bass: track.bass)
            XCTAssertEqual(parts.count, track.bass.count, track.name)
            XCTAssertEqual(spans(parts), track.spans.map { Span(bar: $0.bar, part: $0.part) }, track.name)
        }
    }

    // MARK: 2. Nothing to go on

    func testNoBarsAndNoBassAreBreakdown() {
        XCTAssertEqual(RekordboxSections.parts(bass: []), [])
        XCTAssertEqual(RekordboxSections.parts(bass: bass((40, 0))), [TrackPart](repeating: .breakdown, count: 40))
        XCTAssertEqual(RekordboxSections.parts(bass: [0]), [.breakdown])
    }

    func testBassThatIsNegativeOrNotANumberCountsAsZero() {
        for odd in [-5.0, -.infinity, .infinity, .nan] {
            XCTAssertEqual(RekordboxSections.parts(bass: bass((12, odd))), [TrackPart](repeating: .breakdown, count: 12), "\(odd)")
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
        XCTAssertEqual(RekordboxSections.parts(bass: [40]), [.breakdown])
        XCTAssertEqual(RekordboxSections.parts(bass: [40, 40]), [.breakdown, .breakdown])
        // Exactly as many as it takes is a stretch.
        XCTAssertEqual(RekordboxSections.parts(bass: [40, 40, 40]), [.drop, .drop, .drop])
    }

    func testAConstantBassIsOneDrop() {
        // Every bar is as heavy as the heaviest: nothing tells a drop from the rest.
        XCTAssertEqual(RekordboxSections.parts(bass: bass((20, 30))), [TrackPart](repeating: .drop, count: 20))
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
        // 75 is heavy against a top of 100 and under 80 % of the other stretch's mean.
        expect(
            bass((12, 0), (16, 100), (12, 0), (16, 75), (12, 0)),
            [(1, .breakdown), (5, .build), (13, .drop), (29, .breakdown), (41, .build), (57, .breakdown)])
        // The other way round the lead-in has no build of its own before it; the drop has its eight.
        expect(
            bass((12, 0), (16, 75), (12, 0), (16, 100), (12, 0)),
            [(1, .breakdown), (13, .build), (29, .breakdown), (33, .build), (41, .drop), (57, .breakdown)])
    }

    func testAStretchAtEightyPercentOfTheHeaviestIsADrop() {
        expect(
            bass((12, 0), (16, 100), (12, 0), (16, 80), (12, 0)),
            [(1, .breakdown), (5, .build), (13, .drop), (29, .breakdown), (33, .build), (41, .drop), (57, .breakdown)])
        expect(
            bass((12, 0), (16, 100), (12, 0), (16, 79), (12, 0)),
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
        let parts = RekordboxSections.parts(bass: levels)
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
                part: .drop)
        }
        let before = RekordboxTrackMap(beats: beats, bars: bars)
        var map = before
        RekordboxSections.apply(to: &map)

        XCTAssertEqual(map.bars.map(\.part), RekordboxSections.parts(bass: levels))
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

    // MARK: 11. The numbers

    func testTheConstantsAreTheTunedOnes() {
        // Tuned against real drop times. A change here is a decision, not a side effect.
        XCTAssertEqual(RekordboxSections.heavyPercentile, 0.85)
        XCTAssertEqual(RekordboxSections.enterShare, 0.70)
        XCTAssertEqual(RekordboxSections.enterBars, 3)
        XCTAssertEqual(RekordboxSections.leaveShare, 0.65)
        XCTAssertEqual(RekordboxSections.leaveBars, 3)
        XCTAssertEqual(RekordboxSections.dropShare, 0.80)
        XCTAssertEqual(RekordboxSections.buildBars, 8)
    }
}
