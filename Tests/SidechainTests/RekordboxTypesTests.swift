import XCTest
@testable import SidechainTempo

/// The shared rekordbox types: the lookups of a track map and the table of memory locations.
final class RekordboxTypesTests: XCTestCase {
    /// 120 BPM, a beat every 500 ms from 100 ms, beat 1 first; a bar every four beats.
    private func map(beats count: Int = 16, parts: [TrackPart] = [.breakdown, .build, .drop, .drop]) -> RekordboxTrackMap {
        let beats = (0..<count).map { RekordboxBeat(numberInBar: $0 % 4 + 1, bpm: 120, timeMs: 100 + Double($0) * 500) }
        let bars = stride(from: 0, to: count, by: 4).enumerated().map { index, first in
            RekordboxBar(
                firstBeat: first, startMs: beats[first].timeMs, endMs: beats[first].timeMs + 2000, bass: 0,
                part: parts.indices.contains(index) ? parts[index] : .breakdown)
        }
        return RekordboxTrackMap(beats: beats, bars: bars)
    }

    func testBeatPositionCountsBeatsFromTheFirstOne() throws {
        let track = map()
        XCTAssertEqual(track.beatPosition(atMs: 100), 0)
        XCTAssertEqual(track.beatPosition(atMs: 350), 0.5)
        XCTAssertEqual(track.beatPosition(atMs: 600), 1)
        XCTAssertEqual(try XCTUnwrap(track.beatPosition(atMs: 2225)), 4.25, accuracy: 1e-9)
        XCTAssertEqual(track.beatPosition(atMs: 7600), 15, "the last beat")
        // Outside the grid its tempo runs on: 500 ms a beat.
        XCTAssertEqual(track.beatPosition(atMs: -150), -0.5)
        XCTAssertEqual(track.beatPosition(atMs: 8100), 16)
        XCTAssertNil(track.beatPosition(atMs: .nan))
        XCTAssertNil(RekordboxTrackMap(beats: [], bars: []).beatPosition(atMs: 5))
        // A grid whose tempo changes: the beats themselves say how long each one is.
        let uneven = RekordboxTrackMap(
            beats: [
                RekordboxBeat(numberInBar: 1, bpm: 120, timeMs: 0), RekordboxBeat(numberInBar: 2, bpm: 60, timeMs: 500),
                RekordboxBeat(numberInBar: 3, bpm: 60, timeMs: 1500),
            ], bars: [])
        XCTAssertEqual(uneven.beatPosition(atMs: 1000), 1.5)
        XCTAssertEqual(uneven.beatPosition(atMs: 2500), 3, "after the last beat at its tempo, 60")
        // One beat alone still counts, with its tempo both ways.
        let single = RekordboxTrackMap(beats: [RekordboxBeat(numberInBar: 1, bpm: 150, timeMs: 1000)], bars: [])
        XCTAssertEqual(single.beatPosition(atMs: 1400), 1)
        XCTAssertEqual(single.beatPosition(atMs: 600), -1)
    }

    func testBarIndexIsTheLastBarThatHasStarted() {
        let track = map()
        XCTAssertNil(track.barIndex(atMs: 99), "before the first bar")
        XCTAssertEqual(track.barIndex(atMs: 100), 0)
        XCTAssertEqual(track.barIndex(atMs: 2099), 0)
        XCTAssertEqual(track.barIndex(atMs: 2100), 1)
        XCTAssertEqual(track.barIndex(atMs: 6100), 3)
        XCTAssertEqual(track.barIndex(atMs: 99_000), 3, "past the end it is still the last bar")
        XCTAssertNil(track.barIndex(atMs: .nan))
        XCTAssertNil(RekordboxTrackMap(beats: [], bars: []).barIndex(atMs: 0))
    }

    func testBarsUntilThePartChanges() {
        let track = map()
        XCTAssertEqual(track.barsUntilPartChanges(from: 0), 1)
        XCTAssertEqual(track.barsUntilPartChanges(from: 1), 1)
        XCTAssertNil(track.barsUntilPartChanges(from: 2), "drop to the end")
        XCTAssertNil(track.barsUntilPartChanges(from: 3))
        XCTAssertNil(track.barsUntilPartChanges(from: 9))
        XCTAssertNil(track.barsUntilPartChanges(from: -1))
        let long = map(beats: 24, parts: [.breakdown, .breakdown, .breakdown, .build, .build, .drop])
        XCTAssertEqual(long.barsUntilPartChanges(from: 0), 3)
        XCTAssertEqual(long.barsUntilPartChanges(from: 2), 1)
        XCTAssertEqual(long.barsUntilPartChanges(from: 3), 2)
    }

    func testADeckSaysWhereItIsInMilliseconds() {
        let deck = RekordboxDeck(bpm: 145, positionSamples: 44_100 * 3 / 2, title: "T", artist: "A", analysisPath: "")
        XCTAssertEqual(deck.positionMs, 1500)
        XCTAssertFalse(deck.isEmpty)
        XCTAssertTrue(RekordboxDeck(bpm: 0, positionSamples: 0, title: "", artist: "", analysisPath: "").isEmpty)
        let reading = RekordboxReading(masterDeck: 1, decks: [deck, deck])
        XCTAssertEqual(reading.master, deck)
        XCTAssertNil(RekordboxReading(masterDeck: 2, decks: [deck, deck]).master)
        XCTAssertNil(RekordboxReading(masterDeck: 0, decks: []).master)
    }

    func testOffsetsAreFoundByVersionAndArchitecture() throws {
        let found = try XCTUnwrap(RekordboxOffsets.find(version: "7.2.18.0311", architecture: "arm64"))
        XCTAssertEqual(found.version, "7.2.18")
        XCTAssertEqual(found.deckCount, 4, "a controller with four channels has four decks")
        XCTAssertEqual(found.masterDeck, [0x4EF7128, 0x20, 0x278, 0x124])
        // Decks 3 and 4: the same table, one and two slots further on (a slot is 8 bytes).
        XCTAssertEqual(found.tempo.map { $0[1] }, [0x0, 0x8, 0x10, 0x18])
        XCTAssertEqual(found.position.map { $0[1] }, [0x0, 0x8, 0x10, 0x18])
        XCTAssertEqual(found.trackText.map { $0[1] }, [0x0, 0x8, 0x10, 0x18])
        XCTAssertEqual(found.analysisPath.map { $0[1] }, [0x8, 0x10, 0x18, 0x20])
        XCTAssertEqual(found.tempo[3], [0x4EB1588, 0x18, 0x2C8, 0x188])
        XCTAssertEqual(found.position[2], [0x4EB1588, 0x10, 0x2C8, 0x120])
        XCTAssertEqual(found.analysisPath[3], [0x4EF7B58, 0x20, 0x3F0, 0x0])
        XCTAssertEqual(found.trackText[2], [0x4EB1588, 0x10, 0x270, 0x38, 0x48, 0x28, 0xF0, 0x6])
        XCTAssertEqual(found.trackText[3], [0x4EB1588, 0x18, 0x270, 0x38, 0x48, 0x28, 0xF0, 0x6])
        XCTAssertEqual(found.tempo[1], [0x4EB1588, 0x8, 0x2C8, 0x188])
        XCTAssertEqual(found.position[0], [0x4EB1588, 0x0, 0x2C8, 0x120])
        XCTAssertEqual(found.analysisPath[0], [0x4EF7B58, 0x8, 0x3F0, 0x0])
        XCTAssertNotNil(RekordboxOffsets.find(version: "7.2.18", architecture: "arm64"))
        XCTAssertNil(RekordboxOffsets.find(version: "7.2.180", architecture: "arm64"), "another version that starts alike")
        XCTAssertNil(RekordboxOffsets.find(version: "7.3.0.0379", architecture: "arm64"))
        // The Intel build of the same version: other starting addresses, the same steps after them.
        let intel = try XCTUnwrap(RekordboxOffsets.find(version: "7.2.18.0311", architecture: "x86_64"))
        XCTAssertEqual(intel.deckCount, 4)
        XCTAssertEqual(intel.masterDeck, [0x53710A8, 0x20, 0x278, 0x124])
        XCTAssertEqual(Array(intel.tempo.prefix(2)), [[0x532AD90, 0x0, 0x2C8, 0x188], [0x532AD90, 0x8, 0x2C8, 0x188]])
        XCTAssertEqual(intel.position[1], [0x532AD90, 0x8, 0x2C8, 0x120])
        XCTAssertEqual(Array(intel.analysisPath.prefix(2)), [[0x5371AE8, 0x8, 0x3F0, 0x0], [0x5371AE8, 0x10, 0x3F0, 0x0]])
        XCTAssertEqual(intel.tempo[3], [0x532AD90, 0x18, 0x2C8, 0x188])
        XCTAssertEqual(intel.analysisPath[2], [0x5371AE8, 0x18, 0x3F0, 0x0])
        // Every chain of one build starts at one of its three addresses and goes on as the other build's.
        for (mine, theirs) in [(intel.tempo, found.tempo), (intel.position, found.position), (intel.analysisPath, found.analysisPath)] {
            XCTAssertEqual(mine.map { Array($0.dropFirst()) }, theirs.map { Array($0.dropFirst()) })
        }
        XCTAssertEqual(intel.trackText.map { Array($0.dropFirst()) }, found.trackText.map { Array($0.dropFirst()) })
        XCTAssertEqual(intel.masterDeck.dropFirst(), found.masterDeck.dropFirst())
        XCTAssertNil(RekordboxOffsets.find(version: "7.3.0.0379", architecture: "x86_64"))
        XCTAssertNil(RekordboxOffsets.find(version: "7.2.18.0311", architecture: "ppc"), "an architecture nobody has")
        XCTAssertNil(RekordboxOffsets.find(version: "", architecture: "arm64"))
    }

    /// The offsets follow the half of rekordbox that runs, read from the header it is loaded with.
    func testTheArchitectureIsReadFromTheProgramsHeader() {
        func header(cpu: UInt32, fileType: UInt32 = 2, magic: UInt32 = 0xFEED_FACF) -> [UInt8] {
            [magic, cpu, 0, fileType].flatMap { word in (0..<4).map { UInt8(truncatingIfNeeded: word >> (8 * $0)) } }
        }
        XCTAssertEqual(RekordboxOffsets.architecture(ofMachHeader: header(cpu: 0x0100_000C)), "arm64")
        XCTAssertEqual(RekordboxOffsets.architecture(ofMachHeader: header(cpu: 0x0100_0007)), "x86_64")
        XCTAssertEqual(RekordboxOffsets.architecture(ofMachHeader: header(cpu: 0x0100_0007) + [9, 9, 9]), "x86_64", "more bytes are fine")
        XCTAssertNil(RekordboxOffsets.architecture(ofMachHeader: header(cpu: 0x0100_000C, fileType: 6)), "a library, not the program")
        XCTAssertNil(RekordboxOffsets.architecture(ofMachHeader: header(cpu: 0x0100_000C, fileType: 7)), "a loader")
        XCTAssertNil(RekordboxOffsets.architecture(ofMachHeader: header(cpu: 7)), "32-bit Intel")
        XCTAssertNil(RekordboxOffsets.architecture(ofMachHeader: header(cpu: 0x0100_000C, magic: 0xFEED_FACE)), "a 32-bit header")
        XCTAssertNil(RekordboxOffsets.architecture(ofMachHeader: header(cpu: 0x0100_000C, magic: 0xCFFA_EDFE)), "the other byte order")
        XCTAssertNil(RekordboxOffsets.architecture(ofMachHeader: Array(header(cpu: 0x0100_000C).prefix(15))))
        XCTAssertNil(RekordboxOffsets.architecture(ofMachHeader: []))
        // Every architecture the header can name has offsets for the supported version.
        for architecture in ["arm64", "x86_64"] {
            XCTAssertNotNil(RekordboxOffsets.find(version: "7.2.18.0311", architecture: architecture))
        }
        XCTAssertTrue(RekordboxOffsets.knows(version: "7.2.18.0311"))
        XCTAssertTrue(RekordboxOffsets.knows(version: "7.2.18"))
        XCTAssertFalse(RekordboxOffsets.knows(version: "7.2.180"))
        XCTAssertFalse(RekordboxOffsets.knows(version: "7.3.0.0379"))
        XCTAssertFalse(RekordboxOffsets.knows(version: ""))
    }

    func testTitleAndArtistComeOutOfTheTrackText() {
        let text = "Title: his name is (VIP) 🅴\nArtist: Tynan\nAlbum: his name is (VIP)"
        XCTAssertEqual(RekordboxOffsets.titleAndArtist(fromTrackText: text).title, "his name is (VIP) 🅴")
        XCTAssertEqual(RekordboxOffsets.titleAndArtist(fromTrackText: text).artist, "Tynan")
        let bare = RekordboxOffsets.titleAndArtist(fromTrackText: "Title: Robo Kitty (WOOLI FLIP)\r\nArtist: \nAlbum: ")
        XCTAssertEqual(bare.title, "Robo Kitty (WOOLI FLIP)")
        XCTAssertEqual(bare.artist, "")
        XCTAssertEqual(RekordboxOffsets.titleAndArtist(fromTrackText: "").title, "")
        XCTAssertEqual(RekordboxOffsets.titleAndArtist(fromTrackText: "garbage\nmore").artist, "")
    }

    func testTheFixturesAreWholeTracks() {
        XCTAssertEqual(RekordboxBassFixtures.all.map(\.bass.count), [52, 100, 158, 100, 132, 118])
        XCTAssertEqual(RekordboxBassFixtures.all.map(\.mid.count), RekordboxBassFixtures.all.map(\.bass.count))
        for track in RekordboxBassFixtures.all {
            XCTAssertEqual(track.spans.first?.bar, 1, track.name)
            XCTAssertEqual(track.spans.map(\.bar), track.spans.map(\.bar).sorted(), track.name)
        }
    }
}
