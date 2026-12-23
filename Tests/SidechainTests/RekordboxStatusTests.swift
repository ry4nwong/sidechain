import XCTest

@testable import SidechainEngine
@testable import SidechainTempo

/// What the app says about the rekordbox beat source, and what a part of a track means for Auto
/// and for Energy. The texts are checked in English, the source language.
final class RekordboxStatusTests: XCTestCase {
    private typealias Info = RekordboxStatus.Info

    private func following(
        title: String = "STRANGERS", artist: String = "ALLEYCVT", bpm: Double = 145, playing: Bool = true, bar: Int? = 49,
        beat: Int? = 1, part: TrackPart? = .drop, toNext: Int? = 16, next: TrackPart? = .breakdown
    ) -> RekordboxStatus {
        .following(
            Info(
                title: title, artist: artist, bpm: bpm, playing: playing, bar: bar, beatInBar: beat, part: part, barsToNextPart: toNext,
                nextPart: next))
    }

    // MARK: Parts

    func testAPartPlaysTheLevelOfAutoWithTheSameName() {
        XCTAssertEqual(RekordboxWording.level(.breakdown), .quiet)
        XCTAssertEqual(RekordboxWording.level(.build), .medium)
        XCTAssertEqual(RekordboxWording.level(.drop), .loud)
        XCTAssertEqual(RekordboxWording.label(.breakdown), "Breakdown")
        XCTAssertEqual(RekordboxWording.label(.build), "Build")
        XCTAssertEqual(RekordboxWording.label(.drop), "Drop")
        for part in TrackPart.allCases {
            XCTAssertEqual(RekordboxWording.label(part), RekordboxWording.level(part).label, "Auto's own word")
        }
    }

    func testADropPushesEnergyAllTheWayABuildHalfwayAndABreakdownNotAtAll() {
        XCTAssertEqual(RekordboxWording.drive(.breakdown), 0)
        XCTAssertEqual(RekordboxWording.drive(.build), 0.5)
        XCTAssertEqual(RekordboxWording.drive(.drop), 1)
        XCTAssertEqual(RekordboxWording.drive(nil), 0, "no part known: nothing is pushed")
    }

    // MARK: The Tempo pill

    func testTheShortLineOfEveryStatus() {
        XCTAssertEqual(RekordboxWording.short(.off), "rekordbox · off")
        XCTAssertEqual(RekordboxWording.short(.notRunning), "rekordbox · not running")
        XCTAssertEqual(RekordboxWording.short(.unknownVersion("7.3.0.0379")), "rekordbox · 7.3.0 not supported")
        XCTAssertEqual(RekordboxWording.short(.unknownVersion("")), "rekordbox · version not supported")
        XCTAssertEqual(RekordboxWording.short(.notReadable), "rekordbox · re-sign needed")
        XCTAssertEqual(RekordboxWording.short(.noTrack), "rekordbox · no track")
        XCTAssertEqual(RekordboxWording.short(.noAnalysis(title: "STRANGERS")), "rekordbox · no analysis")
        XCTAssertEqual(RekordboxWording.short(following()), "rekordbox · 145.0 BPM")
        XCTAssertEqual(RekordboxWording.short(following(bpm: 129.6)), "rekordbox · 129.6 BPM")
        XCTAssertEqual(RekordboxWording.short(following(playing: false)), "rekordbox · paused")
    }

    // MARK: The line in Setup

    func testTheLineInSetupSaysWhatIsFollowedWhereAndWhatComesNext() {
        XCTAssertEqual(
            RekordboxWording.detail(following()), "Following STRANGERS by ALLEYCVT · bar 49, beat 1 · Drop · Breakdown in 16 bars")
        XCTAssertEqual(
            RekordboxWording.detail(following(bar: 32, beat: 4, part: .build, toNext: 1, next: .drop)),
            "Following STRANGERS by ALLEYCVT · bar 32, beat 4 · Build · Drop in 1 bar")
    }

    func testTheLineInSetupLeavesOutWhatIsNotKnown() {
        XCTAssertEqual(
            RekordboxWording.detail(following(artist: "", toNext: nil, next: nil)), "Following STRANGERS · bar 49, beat 1 · Drop",
            "no artist, and a part that stays to the end")
        XCTAssertEqual(
            RekordboxWording.detail(following(bar: nil, beat: nil, part: .breakdown, toNext: nil, next: nil)),
            "Following STRANGERS by ALLEYCVT · Breakdown", "before the first bar")
        XCTAssertEqual(
            RekordboxWording.detail(following(beat: nil, part: nil, toNext: nil, next: nil)), "Following STRANGERS by ALLEYCVT · bar 49")
        XCTAssertEqual(
            RekordboxWording.detail(following(title: "", artist: "", bar: nil, beat: nil, part: nil, toNext: nil, next: nil)),
            "Following a track without a title")
        XCTAssertEqual(
            RekordboxWording.detail(following(toNext: 16, next: nil)), "Following STRANGERS by ALLEYCVT · bar 49, beat 1 · Drop",
            "bars without the part they lead to say nothing")
    }

    func testAPausedDeckSaysSoAndKeepsItsPlace() {
        XCTAssertEqual(
            RekordboxWording.detail(following(playing: false, part: .breakdown, toNext: 16, next: .breakdown)),
            "Paused on STRANGERS by ALLEYCVT · bar 49, beat 1 · Breakdown · Breakdown in 16 bars")
    }

    func testTheLineInSetupSaysWhatToDoWhenNothingIsFollowed() {
        XCTAssertEqual(RekordboxWording.detail(.off), "rekordbox is not followed.")
        XCTAssertEqual(RekordboxWording.detail(.notRunning), "rekordbox is not running. Open it on this Mac.")
        XCTAssertEqual(RekordboxWording.detail(.noTrack), "No track on the master deck.")
    }

    func testARekordboxThatWasNotReSignedNamesTheScript() {
        let text = RekordboxWording.detail(.notReadable)
        XCTAssertTrue(text.contains("Scripts/resign-rekordbox.sh"), text)
        XCTAssertEqual(
            text, "Sidechain cannot read rekordbox yet. Quit rekordbox, run Scripts/resign-rekordbox.sh once, then open it again.")
    }

    func testAnotherVersionNamesItAndTheOneThatIsRead() {
        let text = RekordboxWording.detail(.unknownVersion("7.3.0.0379"))
        XCTAssertTrue(text.contains("7.3.0"), text)
        XCTAssertTrue(text.contains("7.2.18"), text)
        XCTAssertEqual(text, "rekordbox 7.3.0 is not supported yet. Sidechain reads rekordbox 7.2.18.")
        // A rekordbox whose version could not be read.
        XCTAssertEqual(
            RekordboxWording.detail(.unknownVersion("")),
            "This rekordbox is not supported yet. Sidechain reads rekordbox 7.2.18.")
        XCTAssertEqual(RekordboxWording.supportedVersions, "7.2.18")
        XCTAssertEqual(RekordboxWording.shortVersion("7.2.18.0311"), "7.2.18")
        XCTAssertEqual(RekordboxWording.shortVersion("7.3"), "7.3")
    }

    func testATrackWithoutAnalysisIsNamed() {
        let text = RekordboxWording.detail(.noAnalysis(title: "his name is (VIP) 🅴"))
        XCTAssertTrue(text.contains("his name is (VIP) 🅴"), text)
        XCTAssertEqual(text, "No analysis found for his name is (VIP) 🅴. Analyse the track in rekordbox, then load it again.")
        XCTAssertEqual(
            RekordboxWording.detail(.noAnalysis(title: "")),
            "No analysis found for this track. Analyse it in rekordbox, then load it again.")
    }

    // MARK: From a reading to a status

    /// 16 bars at 120 BPM: Breakdown ×4, Build ×4, Drop ×8.
    private func map() -> RekordboxTrackMap {
        let beats = (0..<64).map { RekordboxBeat(numberInBar: $0 % 4 + 1, bpm: 120, timeMs: Double($0) * 500) }
        var bars: [RekordboxBar] = []
        for index in 0..<16 {
            let part: TrackPart = index < 4 ? .breakdown : (index < 8 ? .build : .drop)
            let start = Double(index) * 2000
            bars.append(RekordboxBar(firstBeat: index * 4, startMs: start, endMs: start + 2000, bass: 0, part: part))
        }
        return RekordboxTrackMap(beats: beats, bars: bars)
    }

    private func deck(
        bpm: Double = 120, title: String = "STRANGERS", artist: String = "ALLEYCVT", path: String = "/a/ANLZ0000.DAT"
    ) -> RekordboxDeck {
        RekordboxDeck(bpm: bpm, positionSamples: 0, title: title, artist: artist, analysisPath: path)
    }

    private func output(
        playing: Bool = true, part: TrackPart? = .build, bar: Int? = 5, beat: Int? = 3, toNext: Int? = 4, bpm: Double? = 120
    ) -> RekordboxFollower.Output {
        RekordboxFollower.Output(beat: .ignore, playing: playing, part: part, bar: bar, beatInBar: beat, barsToNextPart: toNext, bpm: bpm)
    }

    func testAReadingWithAMapIsFollowedAndNamesThePartThatComesNext() {
        let status = RekordboxStatus.reading(deck: deck(), map: map(), output: output())
        XCTAssertEqual(
            status,
            .following(
                Info(
                    title: "STRANGERS", artist: "ALLEYCVT", bpm: 120, playing: true, bar: 5, beatInBar: 3, part: .build, barsToNextPart: 4,
                    nextPart: .drop)))
        XCTAssertEqual(RekordboxWording.detail(status), "Following STRANGERS by ALLEYCVT · bar 5, beat 3 · Build · Drop in 4 bars")
    }

    func testThePartThatStaysToTheEndHasNoNextPart() {
        let last = RekordboxStatus.reading(deck: deck(), map: map(), output: output(part: .drop, bar: 12, beat: 1, toNext: nil))
        guard case .following(let info) = last else { return XCTFail("\(last)") }
        XCTAssertNil(info.barsToNextPart)
        XCTAssertNil(info.nextPart)
        // A count that points past the last bar is not shown either.
        let past = RekordboxStatus.reading(deck: deck(), map: map(), output: output(part: .drop, bar: 12, beat: 1, toNext: 9))
        guard case .following(let beyond) = past else { return XCTFail("\(past)") }
        XCTAssertNil(beyond.barsToNextPart)
        XCTAssertNil(beyond.nextPart)
    }

    func testTheTempoIsRoundedToATenthSoASteadyTrackGivesTheSameStatus() {
        let one = RekordboxStatus.reading(deck: deck(), map: map(), output: output(bpm: 144.9987))
        let two = RekordboxStatus.reading(deck: deck(), map: map(), output: output(bpm: 145.0012))
        XCTAssertEqual(one, two)
        XCTAssertEqual(RekordboxWording.short(one), "rekordbox · 145.0 BPM")
    }

    func testAPausedReadingIsStillFollowed() {
        let status = RekordboxStatus.reading(
            deck: deck(), map: map(), output: output(playing: false, part: .breakdown, bar: 9, beat: 1, toNext: nil))
        XCTAssertEqual(RekordboxWording.short(status), "rekordbox · paused")
        XCTAssertEqual(RekordboxWording.detail(status), "Paused on STRANGERS by ALLEYCVT · bar 9, beat 1 · Breakdown")
    }

    func testNoDeckAnEmptyDeckAndADeckWithoutATrackAreNoTrack() {
        let nothing = output(playing: false, part: nil, bar: nil, beat: nil, toNext: nil, bpm: nil)
        XCTAssertEqual(RekordboxStatus.reading(deck: nil, map: nil, output: nothing), .noTrack)
        XCTAssertEqual(RekordboxStatus.reading(deck: deck(bpm: 0, title: "", artist: "", path: ""), map: nil, output: nothing), .noTrack)
        XCTAssertEqual(
            RekordboxStatus.reading(deck: deck(title: "", artist: "", path: ""), map: nil, output: nothing), .noTrack,
            "a tempo alone names no track")
    }

    func testATrackWithoutAMapHasNoAnalysis() {
        let playing = output(part: nil, bar: nil, beat: nil, toNext: nil)
        XCTAssertEqual(RekordboxStatus.reading(deck: deck(path: ""), map: nil, output: playing), .noAnalysis(title: "STRANGERS"))
        XCTAssertEqual(
            RekordboxStatus.reading(deck: deck(title: "", artist: ""), map: nil, output: playing), .noAnalysis(title: ""),
            "a path that could not be read into a map")
    }
}
