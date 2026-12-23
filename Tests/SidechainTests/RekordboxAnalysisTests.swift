import XCTest
@testable import SidechainTempo

/// rekordbox's analysis files (`RekordboxAnalysis`) and its library on disk (`RekordboxLibrary`).
/// Every file here is built in the test: nothing is read from a real rekordbox library.
final class RekordboxAnalysisTests: XCTestCase {
    // MARK: - Building files

    private func u16(_ value: Int) -> [UInt8] { [UInt8(value >> 8 & 0xFF), UInt8(value & 0xFF)] }
    private func u32(_ value: Int) -> [UInt8] { u16(value >> 16 & 0xFFFF) + u16(value & 0xFFFF) }

    /// A tag: its code, the length of its header, its total length, the rest of the header, the body.
    private func tag(_ code: String, header: [UInt8], body: [UInt8]) -> [UInt8] {
        let headerLength = 12 + header.count
        return Array(code.utf8) + u32(headerLength) + u32(headerLength + body.count) + header + body
    }

    /// An analysis file: a 28-byte `PMAI` header and the tags.
    private func file(_ tags: [[UInt8]]) -> Data {
        let body = tags.flatMap { $0 }
        return Data(Array("PMAI".utf8) + u32(28) + u32(28 + body.count) + [UInt8](repeating: 0, count: 16) + body)
    }

    private typealias Entry = (number: Int, tempo: Int, ms: Int)

    /// A beat grid. `declared` is the number of beats the tag claims to hold.
    private func grid(_ entries: [Entry], declared: Int? = nil) -> [UInt8] {
        tag(
            "PQTZ", header: u32(0) + u32(0x0008_0000) + u32(declared ?? entries.count),
            body: entries.flatMap { u16($0.number) + u16($0.tempo) + u32($0.ms) })
    }

    /// `count` beats at one tempo, the first one numbered `first` and falling at `startMs`.
    private func steady(_ count: Int, bpm: Double = 120, first: Int = 1, startMs: Int = 0) -> [Entry] {
        (0..<count).map { index in
            (number: (first - 1 + index) % 4 + 1, tempo: Int((bpm * 100).rounded()), ms: startMs + Int(Double(index) * 60_000 / bpm))
        }
    }

    private func beats(_ entries: [Entry]) -> [RekordboxBeat] {
        entries.map { RekordboxBeat(numberInBar: $0.number, bpm: Double($0.tempo) / 100, timeMs: Double($0.ms)) }
    }

    /// The track's path. `declared` is the length in bytes the tag claims.
    private func path(_ text: String, endsWithZero: Bool = false, declared: Int? = nil) -> [UInt8] {
        var bytes: [UInt8] = []
        for unit in text.utf16 { bytes += u16(Int(unit)) }
        if endsWithZero { bytes += [0, 0] }
        return tag("PPTH", header: u32(declared ?? bytes.count), body: bytes)
    }

    /// A three-band waveform out of its low band: mid and high are filled with other numbers (201
    /// and 202) unless they are given, column by column like `low`.
    private func waveform(
        low: [UInt8], mid: [UInt8]? = nil, high: [UInt8]? = nil, entrySize: Int = 3, perSecond: Int = 150, declared: Int? = nil
    ) -> [UInt8] {
        tag(
            "PWV7", header: u32(entrySize) + u32(declared ?? low.count) + u16(perSecond) + u16(0),
            body: low.indices.flatMap { [mid?[$0] ?? 201, high?[$0] ?? 202, low[$0]] })
    }

    /// The same bytes as a slice that does not start at index 0.
    private func slice(_ data: Data) -> Data {
        let padded = Data([0xEE, 0xEE, 0xEE, 0xEE, 0xEE]) + data
        return padded[5...]
    }

    private func write(_ data: Data, _ name: String, in folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: folder.appendingPathComponent(name))
    }

    private func temporaryRoot() -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("sidechain-rekordbox-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    // MARK: - The beat grid

    func testABeatGridParsesToItsBeats() {
        // 145.00 BPM: a beat every 414 ms (rekordbox stores whole milliseconds).
        let entries: [Entry] = (0..<8).map { (number: $0 % 4 + 1, tempo: 14_500, ms: $0 * 414) }
        let parsed = RekordboxAnalysis.beats(dat: file([path("?/a.flac"), grid(entries)]))
        XCTAssertEqual(parsed.count, 8)
        XCTAssertEqual(parsed.map(\.numberInBar), [1, 2, 3, 4, 1, 2, 3, 4])
        XCTAssertEqual(parsed.map(\.bpm), [Double](repeating: 145, count: 8))
        XCTAssertEqual(parsed.map(\.timeMs), [0, 414, 828, 1242, 1656, 2070, 2484, 2898])
        XCTAssertEqual(RekordboxAnalysis.beats(dat: slice(file([grid(entries)]))), parsed, "a slice that does not start at 0")
        XCTAssertEqual(RekordboxAnalysis.beats(dat: file([path("?/a.flac")])), [], "no grid")
        XCTAssertEqual(RekordboxAnalysis.beats(dat: file([grid([])])), [], "an empty grid")
        // A tempo that is not a whole number, and a time beyond 16 bits.
        let odd = RekordboxAnalysis.beats(dat: file([grid([(number: 2, tempo: 17_437, ms: 4_000_000_000)])]))
        XCTAssertEqual(odd, [RekordboxBeat(numberInBar: 2, bpm: 174.37, timeMs: 4_000_000_000)])
    }

    func testAGridThatStartsOnAPickupPutsTheFirstBarAtItsFirstBeatOne() {
        let entries = steady(7, bpm: 120, first: 3)
        let parsed = RekordboxAnalysis.beats(dat: file([grid(entries)]))
        XCTAssertEqual(parsed.map(\.numberInBar), [3, 4, 1, 2, 3, 4, 1])
        let bars = RekordboxAnalysis.bars(beats: parsed, low: [UInt8](repeating: 9, count: 600), perSecond: 150)
        XCTAssertEqual(bars.first?.firstBeat, 2)
        XCTAssertEqual(bars.first?.startMs, 1000)
        XCTAssertEqual(bars.first?.endMs, 3000)
        XCTAssertEqual(bars.count, 1, "the beat 1 that ends the grid starts a bar of no length, which is left out")
        let map = RekordboxAnalysis.map(dat: file([grid(entries)]), twoEX: nil)
        XCTAssertEqual(map?.bars.map(\.firstBeat), [2], "and so it is without a waveform")
    }

    func testTruncatedDataNeverTrapsAndGivesAPrefixOrNothing() {
        let entries = steady(16, bpm: 145)
        let all = beats(entries)
        let low: [UInt8] = (0..<40).map { UInt8($0) }
        let name = "Tynan - his name is (VIP) (Explicit).flac"
        // The grid in the middle: cutting into the tag after it leaves the grid whole.
        let dat = file([path("?/" + name), grid(entries), tag("PWAV", header: u32(0), body: [1, 2, 3, 4, 5, 6])])
        let twoEX = file([tag("PWV6", header: u32(0), body: [7, 7]), waveform(low: low)])
        var sawWholeGridInCutFile = false
        for length in 0...dat.count {
            for cut in [dat.prefix(length), slice(dat).prefix(length)] {
                let parsed = RekordboxAnalysis.beats(dat: cut)
                XCTAssertEqual(parsed, Array(all.prefix(parsed.count)), "length \(length)")
                if length < dat.count, parsed == all { sawWholeGridInCutFile = true }
                let file = RekordboxAnalysis.fileName(dat: cut)
                XCTAssertTrue(file == nil || file == name, "length \(length)")
                if let map = RekordboxAnalysis.map(dat: cut, twoEX: nil) { XCTAssertEqual(map.beats, parsed) }
            }
        }
        XCTAssertTrue(sawWholeGridInCutFile)
        XCTAssertEqual(RekordboxAnalysis.beats(dat: dat), all)
        XCTAssertEqual(RekordboxAnalysis.fileName(dat: dat), name)
        for length in 0...twoEX.count {
            for cut in [twoEX.prefix(length), slice(twoEX).prefix(length)] {
                guard let band = RekordboxAnalysis.lowBand(twoEX: cut) else { continue }
                XCTAssertEqual(band.values, Array(low.prefix(band.values.count)), "length \(length)")
                XCTAssertEqual(band.perSecond, 150)
            }
        }
        XCTAssertEqual(RekordboxAnalysis.lowBand(twoEX: twoEX)?.values, low)
    }

    func testDataThatIsNotAnAnalysisFileGivesNothing() {
        let entries = steady(8)
        let good = [UInt8](file([path("?/a.flac"), grid(entries), waveform(low: [1, 2, 3])]))
        let pathLength = path("?/a.flac").count
        func nothing(_ bytes: [UInt8], _ message: String, line: UInt = #line) {
            let data = Data(bytes)
            XCTAssertEqual(RekordboxAnalysis.beats(dat: data), [], message, line: line)
            XCTAssertNil(RekordboxAnalysis.lowBand(twoEX: data), message, line: line)
            XCTAssertNil(RekordboxAnalysis.map(dat: data, twoEX: data), message, line: line)
        }
        XCTAssertEqual(RekordboxAnalysis.beats(dat: Data(good)).count, 8)
        XCTAssertNil(RekordboxAnalysis.fileName(dat: Data()))
        nothing([], "empty")
        nothing(Array("PMAI".utf8), "the magic alone")

        var wrongMagic = good
        wrongMagic[3] = UInt8(ascii: "X")
        nothing(wrongMagic, "wrong magic")
        XCTAssertNil(RekordboxAnalysis.fileName(dat: Data(wrongMagic)))

        // The second tag (the grid) says it is 0 bytes long: the walk stops there. What came before is still read.
        var zeroLength = good
        zeroLength.replaceSubrange((28 + pathLength + 8)..<(28 + pathLength + 12), with: u32(0))
        nothing(zeroLength, "a tag length of 0")
        XCTAssertEqual(RekordboxAnalysis.fileName(dat: Data(zeroLength)), "a.flac")

        var tooShort = good
        tooShort.replaceSubrange((28 + pathLength + 8)..<(28 + pathLength + 12), with: u32(11))
        nothing(tooShort, "a tag shorter than its own code and lengths")

        var pastTheEnd = good
        pastTheEnd.replaceSubrange((28 + pathLength + 8)..<(28 + pathLength + 12), with: u32(good.count))
        nothing(pastTheEnd, "a tag length past the end")
        var huge = good
        huge.replaceSubrange((28 + pathLength + 8)..<(28 + pathLength + 12), with: [0xFF, 0xFF, 0xFF, 0xFF])
        nothing(huge, "the largest tag length there is")

        var firstTagPastTheEnd = good
        firstTagPastTheEnd.replaceSubrange(36..<40, with: u32(good.count))
        nothing(firstTagPastTheEnd, "the first tag past the end")
        XCTAssertNil(RekordboxAnalysis.fileName(dat: Data(firstTagPastTheEnd)))

        var headerPastTheEnd = good
        headerPastTheEnd.replaceSubrange(4..<8, with: [0xFF, 0xFF, 0xFF, 0xFF])
        nothing(headerPastTheEnd, "a file header longer than the file")
        var noHeader = good
        noHeader.replaceSubrange(4..<8, with: u32(0))
        nothing(noHeader, "a file header of no length")

        // A grid whose header is too short to hold the number of beats, and one longer than its tag.
        nothing([UInt8](file([tag("PQTZ", header: u32(0), body: [0, 1, 0x2E, 0xE0, 0, 0, 0, 0])])), "a short grid header")
        var longHeader = [UInt8](file([grid(entries)]))
        longHeader.replaceSubrange(32..<36, with: u32(5000))
        nothing(longHeader, "a grid header longer than its tag")
        nothing([UInt8](repeating: 0xFF, count: 400), "garbage")
        nothing([UInt8](repeating: 0, count: 400), "zeros")
    }

    func testTheNumberOfBeatsIsCappedByWhatTheTagHolds() {
        let entries = steady(3)
        XCTAssertEqual(RekordboxAnalysis.beats(dat: file([grid(entries, declared: 1000)])), beats(entries))
        XCTAssertEqual(RekordboxAnalysis.beats(dat: file([grid(entries, declared: 2)])), Array(beats(entries).prefix(2)))
        // Half an entry at the end is not a beat.
        var ragged = grid(entries, declared: 1000)
        ragged.replaceSubrange(8..<12, with: u32(ragged.count + 4))
        ragged += [0, 1, 0x2E, 0xE0]
        XCTAssertEqual(RekordboxAnalysis.beats(dat: file([ragged])), beats(entries))
    }

    func testAnEntryThatCannotBeRightEndsTheGridThere() {
        var entries = steady(8)
        func parsed() -> [RekordboxBeat] { RekordboxAnalysis.beats(dat: file([grid(entries)])) }
        entries[5].number = 5
        XCTAssertEqual(parsed(), Array(beats(steady(8)).prefix(5)), "a beat number of 5")
        entries[5].number = 0
        XCTAssertEqual(parsed(), Array(beats(steady(8)).prefix(5)), "a beat number of 0")
        entries = steady(8)
        entries[3].tempo = 0
        XCTAssertEqual(parsed(), Array(beats(steady(8)).prefix(3)), "a tempo of 0")
        entries = steady(8)
        entries[6].ms = entries[5].ms - 1
        XCTAssertEqual(parsed(), Array(beats(steady(8)).prefix(6)), "a time that goes backwards")
        entries = steady(8)
        entries[6].ms = entries[5].ms
        XCTAssertEqual(parsed().count, 8, "the same time twice is not backwards")
        entries = steady(8)
        entries[0].number = 9
        XCTAssertEqual(parsed(), [], "the very first entry")
        XCTAssertNil(RekordboxAnalysis.map(dat: file([grid(entries)]), twoEX: nil))
    }

    // MARK: - The file name

    func testTheFileNameIsTheLastComponentOfThePath() {
        let name = "Tynan - his name is (VIP) (Explicit).flac"
        XCTAssertEqual(RekordboxAnalysis.fileName(dat: file([path("?/" + name)])), name)
        XCTAssertEqual(RekordboxAnalysis.fileName(dat: file([path("?/" + name, endsWithZero: true)])), name)
        XCTAssertEqual(RekordboxAnalysis.fileName(dat: slice(file([grid(steady(4)), path("?/" + name, endsWithZero: true)]))), name)
        let full = "/Users/dj/Music/Sub Focus/Ødyssey – 🅴 mix.mp3"
        XCTAssertEqual(RekordboxAnalysis.fileName(dat: file([path(full)])), "Ødyssey – 🅴 mix.mp3")
        XCTAssertEqual(RekordboxAnalysis.fileName(dat: file([path("bare.wav")])), "bare.wav", "a path without a folder")
        XCTAssertNil(RekordboxAnalysis.fileName(dat: file([grid(steady(4))])), "no path")
        XCTAssertNil(RekordboxAnalysis.fileName(dat: file([path("")])))
        XCTAssertNil(RekordboxAnalysis.fileName(dat: file([path("", endsWithZero: true)])))
        XCTAssertNil(RekordboxAnalysis.fileName(dat: file([path("?/folder/")])), "a folder is not a file name")
        // The length in the tag is capped by what the tag holds, and may be shorter than it.
        XCTAssertEqual(RekordboxAnalysis.fileName(dat: file([path("?/a.flac", declared: 9999)])), "a.flac")
        XCTAssertEqual(RekordboxAnalysis.fileName(dat: file([path("?/a.flac", declared: 8)])), "a.")
        XCTAssertEqual(RekordboxAnalysis.fileName(dat: file([path("?/a.flac", declared: 9)])), "a.", "half a character is none")
        // Half of a pair of UTF-16 is replaced, not a trap.
        let broken = tag("PPTH", header: u32(6), body: [0, 0x61, 0xD8, 0x3C, 0, 0x62])
        XCTAssertEqual(RekordboxAnalysis.fileName(dat: file([broken])), "a\u{FFFD}b")
    }

    // MARK: - The waveform

    func testTheLowBandIsTheThirdByteOfEveryEntry() throws {
        let body: [UInt8] = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12]
        let plain = tag("PWV7", header: u32(3) + u32(4) + u16(150) + u16(0), body: body)
        let band = try XCTUnwrap(RekordboxAnalysis.lowBand(twoEX: file([tag("PWV6", header: u32(0), body: [9, 9, 9]), plain])))
        XCTAssertEqual(band.values, [3, 6, 9, 12])
        XCTAssertEqual(band.perSecond, 150)
        XCTAssertEqual(RekordboxAnalysis.lowBand(twoEX: slice(file([plain])))?.values, [3, 6, 9, 12])

        XCTAssertNil(RekordboxAnalysis.lowBand(twoEX: file([waveform(low: [1, 2], entrySize: 2)])), "two bytes an entry")
        XCTAssertNil(RekordboxAnalysis.lowBand(twoEX: file([waveform(low: [1, 2], entrySize: 6)])))
        XCTAssertNil(RekordboxAnalysis.lowBand(twoEX: file([grid(steady(4))])), "no waveform")
        XCTAssertEqual(RekordboxAnalysis.lowBand(twoEX: file([waveform(low: [1, 2], perSecond: 0)]))?.perSecond, 150)
        XCTAssertEqual(RekordboxAnalysis.lowBand(twoEX: file([waveform(low: [1, 2], perSecond: 75)]))?.perSecond, 75)
        // The number of entries is capped by what the tag holds; a part of an entry is none.
        XCTAssertEqual(RekordboxAnalysis.lowBand(twoEX: file([waveform(low: [5, 6, 7], declared: 70_000)]))?.values, [5, 6, 7])
        XCTAssertEqual(RekordboxAnalysis.lowBand(twoEX: file([waveform(low: [5, 6, 7], declared: 2)]))?.values, [5, 6])
        let ragged = tag("PWV7", header: u32(3) + u32(9) + u16(150) + u16(0), body: [1, 2, 3, 4, 5])
        XCTAssertEqual(RekordboxAnalysis.lowBand(twoEX: file([ragged]))?.values, [3])
        let empty = try XCTUnwrap(RekordboxAnalysis.lowBand(twoEX: file([waveform(low: [])])))
        XCTAssertEqual(empty.values, [])

        // Both bands at once: the mids are the first byte of every entry, the low end the third.
        let both = try XCTUnwrap(RekordboxAnalysis.bands(twoEX: file([plain])))
        XCTAssertEqual(both.mid, [1, 4, 7, 10])
        XCTAssertEqual(both.low, [3, 6, 9, 12])
        XCTAssertEqual(both.perSecond, 150)
        XCTAssertEqual(RekordboxAnalysis.bands(twoEX: file([ragged]))?.mid, [1], "as many mids as low ends")
        XCTAssertNil(RekordboxAnalysis.bands(twoEX: file([grid(steady(4))])))
        // A header too short for the fields.
        XCTAssertNil(RekordboxAnalysis.lowBand(twoEX: file([tag("PWV7", header: u32(3) + u32(1), body: [1, 2, 3])])))
    }

    // MARK: - The waveform as a picture

    func testThePictureHasTheThreeBandsOfEveryEntry() throws {
        // Mid, high, low: the order of the bytes in an entry. Ten columns a second are kept as they are.
        let body: [UInt8] = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12]
        let plain = tag("PWV7", header: u32(3) + u32(4) + u16(10) + u16(0), body: body)
        let picture = try XCTUnwrap(RekordboxAnalysis.waveform(twoEX: file([tag("PWV6", header: u32(0), body: [9, 9, 9]), plain])))
        XCTAssertEqual(picture.mid, [1, 4, 7, 10])
        XCTAssertEqual(picture.high, [2, 5, 8, 11])
        XCTAssertEqual(picture.low, [3, 6, 9, 12])
        XCTAssertEqual(picture.columnsPerSecond, 10)
        XCTAssertEqual(picture.durationMs, 400)
        XCTAssertEqual(RekordboxAnalysis.waveform(twoEX: slice(file([plain]))), picture, "a slice that does not start at 0")
        // The same bands as the ones the bars are made from.
        let bands = try XCTUnwrap(RekordboxAnalysis.bands(twoEX: file([plain])))
        XCTAssertEqual(picture.low, bands.low)
        XCTAssertEqual(picture.mid, bands.mid)
        // The helper's own three bands.
        let built = try XCTUnwrap(
            RekordboxAnalysis.waveform(twoEX: file([waveform(low: [7, 8], mid: [30, 40], high: [50, 60], perSecond: 10)])))
        XCTAssertEqual(built, RekordboxWaveform(low: [7, 8], mid: [30, 40], high: [50, 60], columnsPerSecond: 10))
    }

    func testThePictureKeepsTheLoudestOfEveryGroupOfColumns() throws {
        // 150 columns a second: groups of 15, ten a second.
        XCTAssertEqual(RekordboxAnalysis.pictureColumnsPerSecond, 10)
        var low = [UInt8](repeating: 1, count: 45)
        var mid = [UInt8](repeating: 2, count: 45)
        var high = [UInt8](repeating: 3, count: 45)
        low[0] = 90  // first column of the first group
        low[14] = 80
        mid[15] = 70  // first column of the second group
        high[29] = 60  // last column of the second group
        mid[44] = 50  // last column of the third group
        let picture = try XCTUnwrap(RekordboxAnalysis.waveform(twoEX: file([waveform(low: low, mid: mid, high: high)])))
        XCTAssertEqual(picture.low, [90, 1, 1])
        XCTAssertEqual(picture.mid, [2, 70, 50])
        XCTAssertEqual(picture.high, [3, 60, 3])
        XCTAssertEqual(picture.columnsPerSecond, 10)
        XCTAssertEqual(picture.durationMs, 300)
        // Five minutes are 3000 columns.
        let long = try XCTUnwrap(RekordboxAnalysis.waveform(twoEX: file([waveform(low: [UInt8](repeating: 9, count: 45_000))])))
        XCTAssertEqual(long.low.count, 3000)
        XCTAssertEqual(long.mid, [UInt8](repeating: 201, count: 3000))
        XCTAssertEqual(long.high, [UInt8](repeating: 202, count: 3000))
        XCTAssertEqual(long.durationMs, 300_000)
    }

    func testAShortLastGroupStillGivesAColumn() throws {
        var low = [UInt8](repeating: 4, count: 31)
        low[30] = 77
        let picture = try XCTUnwrap(RekordboxAnalysis.waveform(twoEX: file([waveform(low: low)])))
        XCTAssertEqual(picture.low, [4, 4, 77])
        XCTAssertEqual(picture.mid, [201, 201, 201])
        XCTAssertEqual(picture.high, [202, 202, 202])
        XCTAssertEqual(picture.columnsPerSecond, 10)
        let one = try XCTUnwrap(RekordboxAnalysis.waveform(twoEX: file([waveform(low: [5])])))
        XCTAssertEqual(one, RekordboxWaveform(low: [5], mid: [201], high: [202], columnsPerSecond: 10))
        // The number of entries is capped by what the tag holds; a part of an entry is none.
        XCTAssertEqual(RekordboxAnalysis.waveform(twoEX: file([waveform(low: low, declared: 70_000)])), picture)
        XCTAssertEqual(RekordboxAnalysis.waveform(twoEX: file([waveform(low: low, declared: 16)]))?.low, [4, 4])
        let ragged = tag("PWV7", header: u32(3) + u32(9) + u16(150) + u16(0), body: [1, 2, 3, 4, 5])
        XCTAssertEqual(
            RekordboxAnalysis.waveform(twoEX: file([ragged])), RekordboxWaveform(low: [3], mid: [1], high: [2], columnsPerSecond: 10))
    }

    func testThePictureFollowsTheWaveformsOwnRate() throws {
        let low = [UInt8](repeating: 6, count: 32)
        func picture(_ rate: Int) throws -> RekordboxWaveform {
            try XCTUnwrap(RekordboxAnalysis.waveform(twoEX: file([waveform(low: low, perSecond: rate)])))
        }
        // No rate in the file: 150, as for the bars.
        XCTAssertEqual(try picture(0).columnsPerSecond, 10)
        XCTAssertEqual(try picture(0).low.count, 3)
        // 75 a second: groups of 8 (7.5 rounded), a little under ten a second.
        XCTAssertEqual(try picture(75).columnsPerSecond, 9.375)
        XCTAssertEqual(try picture(75).low.count, 4)
        // Fewer than ten a second already: every column is kept.
        XCTAssertEqual(try picture(4).columnsPerSecond, 4)
        XCTAssertEqual(try picture(4).low.count, 32)
        XCTAssertEqual(try picture(4).durationMs, 8000)
        XCTAssertEqual(try picture(65_535).low.count, 1, "the largest rate a file can name")
    }

    func testThereIsNoPictureWithoutAReadableWaveform() {
        XCTAssertNil(RekordboxAnalysis.waveform(twoEX: Data()))
        XCTAssertNil(RekordboxAnalysis.waveform(twoEX: Data([1, 2, 3])))
        XCTAssertNil(RekordboxAnalysis.waveform(twoEX: file([grid(steady(4))])), "no waveform")
        XCTAssertNil(RekordboxAnalysis.waveform(twoEX: file([tag("PWV6", header: u32(0), body: [1, 2, 3])])))
        XCTAssertNil(RekordboxAnalysis.waveform(twoEX: file([waveform(low: [1, 2], entrySize: 2)])), "two bytes an entry")
        XCTAssertNil(RekordboxAnalysis.waveform(twoEX: file([waveform(low: [1, 2], entrySize: 6)])))
        XCTAssertNil(RekordboxAnalysis.waveform(twoEX: file([waveform(low: [])])), "a waveform without a column is none")
        XCTAssertNil(RekordboxAnalysis.waveform(twoEX: file([waveform(low: [1, 2, 3], declared: 0)])))
        // A header too short for the fields, and one longer than its tag.
        XCTAssertNil(RekordboxAnalysis.waveform(twoEX: file([tag("PWV7", header: u32(3) + u32(1), body: [1, 2, 3])])))
        var longHeader = [UInt8](file([waveform(low: [1, 2, 3])]))
        longHeader.replaceSubrange(32..<36, with: u32(5000))
        XCTAssertNil(RekordboxAnalysis.waveform(twoEX: Data(longHeader)))
        XCTAssertNil(RekordboxAnalysis.waveform(twoEX: Data([UInt8](repeating: 0xFF, count: 400))), "garbage")
        XCTAssertNil(RekordboxAnalysis.waveform(twoEX: Data([UInt8](repeating: 0, count: 400))), "zeros")
        // No duration without a column or without a rate.
        XCTAssertEqual(RekordboxWaveform(low: [], mid: [], high: [], columnsPerSecond: 10).durationMs, 0)
        XCTAssertEqual(RekordboxWaveform(low: [1], mid: [1], high: [1], columnsPerSecond: 0).durationMs, 0)
    }

    func testATruncatedWaveformNeverTrapsAndGivesThePictureOrNothing() throws {
        let low: [UInt8] = (0..<40).map { UInt8($0) }
        let mid: [UInt8] = (0..<40).map { UInt8(100 + $0) }
        let high: [UInt8] = (0..<40).map { UInt8(200 - $0) }
        // The waveform in the middle: cutting into the tag after it leaves the waveform whole.
        let twoEX = file([
            tag("PWV6", header: u32(0), body: [7, 7]), waveform(low: low, mid: mid, high: high),
            tag("PWVC", header: u32(0), body: [1, 2, 3, 4, 5, 6]),
        ])
        let whole = try XCTUnwrap(RekordboxAnalysis.waveform(twoEX: twoEX))
        XCTAssertEqual(whole.low, [14, 29, 39])
        XCTAssertEqual(whole.mid, [114, 129, 139])
        XCTAssertEqual(whole.high, [200, 185, 170])
        var sawWholePictureInCutFile = false
        for length in 0...twoEX.count {
            for cut in [twoEX.prefix(length), slice(twoEX).prefix(length)] {
                guard let picture = RekordboxAnalysis.waveform(twoEX: cut) else { continue }
                XCTAssertEqual(picture, whole, "length \(length)")
                if length < twoEX.count { sawWholePictureInCutFile = true }
            }
        }
        XCTAssertTrue(sawWholePictureInCutFile)
        // A tag that says it holds more columns than it does, at every length of the data. The cut
        // data is a slice of longer data: reading past its end would trap, or give 0xEE, which no
        // column here holds.
        let lone = [UInt8](file([waveform(low: low, mid: mid, high: high, declared: 70_000)]))
        for length in 0...lone.count {
            var bytes = Array(lone.prefix(length))
            // The file and the tag both claim the length the cut data has.
            if bytes.count >= 40 { bytes.replaceSubrange(36..<40, with: u32(bytes.count - 28)) }
            let padded = Data(bytes) + Data([UInt8](repeating: 0xEE, count: 64))
            guard let picture = RekordboxAnalysis.waveform(twoEX: padded.prefix(length)) else { continue }
            XCTAssertFalse(picture.low.contains(0xEE) || picture.mid.contains(0xEE) || picture.high.contains(0xEE), "length \(length)")
            XCTAssertLessThanOrEqual(picture.low.count, whole.low.count, "length \(length)")
            XCTAssertEqual(picture.low.count, picture.mid.count)
            XCTAssertEqual(picture.low.count, picture.high.count)
        }
    }

    // MARK: - Bars

    /// Three bars at 120 BPM, 2000 ms each; the third ends at the last beat, 5500 ms.
    private var threeBars: [RekordboxBeat] { beats(steady(12)) }

    private func columns(_ runs: [(count: Int, value: UInt8)]) -> [UInt8] {
        runs.flatMap { [UInt8](repeating: $0.value, count: $0.count) }
    }

    func testEveryBarHasTheMeanOfItsBass() {
        // 150 columns a second: 300 a bar.
        let low = columns([(300, 10), (300, 100), (300, 40)])
        let bars = RekordboxAnalysis.bars(beats: threeBars, low: low, perSecond: 150)
        XCTAssertEqual(bars.map(\.bass), [10, 100, 40])
        XCTAssertEqual(bars.map(\.firstBeat), [0, 4, 8])
        XCTAssertEqual(bars.map(\.startMs), [0, 2000, 4000])
        XCTAssertEqual(bars.map(\.endMs), [2000, 4000, 5500], "the last bar ends at the last beat of the grid")
        XCTAssertEqual(bars.map(\.part), [.breakdown, .breakdown, .breakdown])

        // Half of the second bar at 10, half at 100.
        let straddling = columns([(450, 10), (450, 100)])
        XCTAssertEqual(RekordboxAnalysis.bars(beats: threeBars, low: straddling, perSecond: 150).map(\.bass), [10, 55, 100])
        // The last bar counts only up to its last beat (column 825): what follows is not in it.
        let tail = columns([(600, 0), (225, 20), (75, 255)])
        XCTAssertEqual(RekordboxAnalysis.bars(beats: threeBars, low: tail, perSecond: 150).map(\.bass), [0, 0, 20])
        // The end of a bar's range is not in it: column 300 belongs to the second bar.
        var edge = [UInt8](repeating: 0, count: 900)
        edge[300] = 255
        XCTAssertEqual(RekordboxAnalysis.bars(beats: threeBars, low: edge, perSecond: 150).map(\.bass), [0, 0.85, 0])
    }

    func testTheColumnsOfABarFollowTheWaveformsOwnRate() {
        // 75 columns a second: 150 a bar.
        let low = columns([(150, 10), (150, 100), (150, 40)])
        XCTAssertEqual(RekordboxAnalysis.bars(beats: threeBars, low: low, perSecond: 75).map(\.bass), [10, 100, 40])
        // Times are rounded down to a column: 145 BPM, a bar from 0 to 1656 ms is columns 0..<248.
        let entries: [Entry] = (0..<9).map { (number: $0 % 4 + 1, tempo: 14_500, ms: $0 * 414) }
        let uneven = columns([(248, 30), (248, 60), (100, 0)])
        let bars = RekordboxAnalysis.bars(beats: beats(entries), low: uneven, perSecond: 150)
        XCTAssertEqual(bars.map(\.bass), [30, 60])
        XCTAssertEqual(bars.map(\.endMs), [1656, 3312])
        // A rate that is no rate counts as 150.
        let plain = columns([(300, 10), (300, 100), (300, 40)])
        for rate in [0, -150, Double.nan, .infinity] {
            XCTAssertEqual(RekordboxAnalysis.bars(beats: threeBars, low: plain, perSecond: rate).map(\.bass), [10, 100, 40], "\(rate)")
        }
    }

    func testAWaveformShorterThanTheTrackDropsTheBarsBeyondIt() {
        let oneBar = columns([(300, 10)])
        XCTAssertEqual(RekordboxAnalysis.bars(beats: threeBars, low: oneBar, perSecond: 150).map(\.firstBeat), [0])
        // A bar the waveform ends in keeps the mean of the columns there are.
        let oneAndAHalf = columns([(300, 10), (150, 100)])
        let bars = RekordboxAnalysis.bars(beats: threeBars, low: oneAndAHalf, perSecond: 150)
        XCTAssertEqual(bars.map(\.firstBeat), [0, 4])
        XCTAssertEqual(bars.map(\.bass), [10, 100])
        XCTAssertEqual(bars.map(\.endMs), [2000, 4000])
        XCTAssertEqual(RekordboxAnalysis.bars(beats: threeBars, low: [7], perSecond: 150).map(\.bass), [7])
    }

    func testAnEmptyLowBandKeepsTheBarsWithNoBass() {
        let bars = RekordboxAnalysis.bars(beats: threeBars, low: [], perSecond: 150)
        XCTAssertEqual(bars.map(\.bass), [0, 0, 0])
        XCTAssertEqual(bars.map(\.firstBeat), [0, 4, 8])
        XCTAssertEqual(bars.map(\.startMs), [0, 2000, 4000])
        XCTAssertEqual(bars.map(\.endMs), [2000, 4000, 5500])
        // The same bars as with a waveform, bass apart.
        let withWaveform = RekordboxAnalysis.bars(beats: threeBars, low: columns([(900, 3)]), perSecond: 150)
        XCTAssertEqual(withWaveform.map(\.firstBeat), bars.map(\.firstBeat))
        XCTAssertEqual(withWaveform.map(\.endMs), bars.map(\.endMs))
    }

    func testGridsWithoutWholeBars() {
        let low = columns([(2000, 50)])
        XCTAssertEqual(RekordboxAnalysis.bars(beats: [], low: low, perSecond: 150), [])
        XCTAssertEqual(RekordboxAnalysis.bars(beats: [], low: [], perSecond: 150), [])
        // No beat 1 at all: no bar.
        let noOne = beats([(2, 12_000, 0), (3, 12_000, 500), (4, 12_000, 1000)])
        XCTAssertEqual(RekordboxAnalysis.bars(beats: noOne, low: low, perSecond: 150), [])
        // A single beat 1: a bar of no length.
        let single = beats([(1, 12_000, 500)])
        XCTAssertEqual(RekordboxAnalysis.bars(beats: single, low: low, perSecond: 150), [])
        XCTAssertEqual(RekordboxAnalysis.bars(beats: single, low: [], perSecond: 150), [])
        // A grid that ends on a beat 1: three bars, the third now 2000 ms long, and no fourth.
        let thirteen = beats(steady(13))
        for band in [low, []] {
            let bars = RekordboxAnalysis.bars(beats: thirteen, low: band, perSecond: 150)
            XCTAssertEqual(bars.map(\.firstBeat), [0, 4, 8])
            XCTAssertEqual(bars.last?.endMs, 6000)
        }
        // Bars that are not four beats long are still bars from one beat 1 to the next.
        let uneven = beats([(1, 12_000, 0), (2, 12_000, 500), (1, 12_000, 1000), (2, 12_000, 1500), (3, 12_000, 2000)])
        let bars = RekordboxAnalysis.bars(beats: uneven, low: low, perSecond: 150)
        XCTAssertEqual(bars.map(\.firstBeat), [0, 2])
        XCTAssertEqual(bars.map(\.endMs), [1000, 2000])
        // Times that are not numbers (never out of a file) are left out without a trap.
        let odd = [
            RekordboxBeat(numberInBar: 1, bpm: 120, timeMs: -500), RekordboxBeat(numberInBar: 1, bpm: 120, timeMs: 2000),
            RekordboxBeat(numberInBar: 1, bpm: 120, timeMs: .nan), RekordboxBeat(numberInBar: 1, bpm: 120, timeMs: .infinity),
            RekordboxBeat(numberInBar: 1, bpm: 120, timeMs: 1e300),
        ]
        XCTAssertEqual(RekordboxAnalysis.bars(beats: odd, low: low, perSecond: 150).map(\.firstBeat), [0])
        XCTAssertEqual(RekordboxAnalysis.bars(beats: odd, low: [], perSecond: 150).map(\.firstBeat), [0])
    }

    /// The mids of a bar are averaged over the same columns as its low end.
    func testEveryBarHasTheMeanOfItsMids() {
        let grid = beats(steady(12))
        let low = columns([(300, 10), (300, 100), (300, 40)])
        let mid = columns([(300, 90), (150, 20), (150, 60), (300, 0)])
        let bars = RekordboxAnalysis.bars(beats: grid, low: low, mid: mid, perSecond: 150)
        XCTAssertEqual(bars.map(\.bass), [10, 100, 40])
        XCTAssertEqual(bars.map(\.mid), [90, 40, 0])
        // Without mids, or with fewer columns of them than of the low end, the missing part is 0.
        XCTAssertEqual(RekordboxAnalysis.bars(beats: grid, low: low, perSecond: 150).map(\.mid), [0, 0, 0])
        let short = RekordboxAnalysis.bars(beats: grid, low: low, mid: Array(mid.prefix(450)), perSecond: 150)
        XCTAssertEqual(short.map(\.mid), [90, 20, 0], "the second bar keeps the mean of the columns there are")
        XCTAssertEqual(short.map(\.bass), [10, 100, 40])
        // An empty low band keeps the bars, with nothing in either band.
        XCTAssertEqual(RekordboxAnalysis.bars(beats: grid, low: [], mid: mid, perSecond: 150).map(\.mid), [0, 0, 0])
    }

    // MARK: - The map

    func testTheMapHoldsBeatsAndBars() throws {
        let entries = steady(12)
        let dat = file([path("?/a.flac"), grid(entries)])
        let twoEX = file([waveform(low: columns([(300, 10), (300, 100), (300, 40)]))])
        let map = try XCTUnwrap(RekordboxAnalysis.map(dat: dat, twoEX: twoEX))
        XCTAssertEqual(map.beats, beats(entries))
        let low = columns([(300, 10), (300, 100), (300, 40)])
        // The helper writes 201 as the mid byte of every entry.
        let mid = [UInt8](repeating: 201, count: low.count)
        XCTAssertEqual(map.bars, RekordboxAnalysis.bars(beats: beats(entries), low: low, mid: mid, perSecond: 150))
        XCTAssertEqual(map.bars.map(\.bass), [10, 100, 40])
        XCTAssertEqual(map.bars.map(\.mid), [201, 201, 201])
        // The waveform's own rate is used.
        let slow = file([waveform(low: columns([(150, 10), (150, 100), (150, 40)]), perSecond: 75)])
        XCTAssertEqual(RekordboxAnalysis.map(dat: dat, twoEX: slow)?.bars.map(\.bass), [10, 100, 40])
    }

    func testTheMapCarriesThePictureAndTheSameBarsAsBefore() throws {
        let entries = steady(12)
        let dat = file([path("?/a.flac"), grid(entries)])
        let low = columns([(300, 10), (300, 100), (300, 40)])
        let mid = columns([(300, 90), (150, 20), (150, 60), (300, 0)])
        let high = columns([(450, 5), (450, 250)])
        let twoEX = file([waveform(low: low, mid: mid, high: high)])
        let map = try XCTUnwrap(RekordboxAnalysis.map(dat: dat, twoEX: twoEX))
        XCTAssertEqual(map.waveform, RekordboxAnalysis.waveform(twoEX: twoEX))
        XCTAssertEqual(map.waveform?.low, columns([(20, 10), (20, 100), (20, 40)]))
        XCTAssertEqual(map.waveform?.mid, columns([(20, 90), (10, 20), (10, 60), (20, 0)]))
        XCTAssertEqual(map.waveform?.high, columns([(30, 5), (30, 250)]))
        XCTAssertEqual(map.waveform?.durationMs, 6000)
        // The bars come from every column of the file, not from the thinned picture.
        XCTAssertEqual(map.bars, RekordboxAnalysis.bars(beats: beats(entries), low: low, mid: mid, perSecond: 150))
        XCTAssertEqual(map.bars.map(\.bass), [10, 100, 40])
        XCTAssertEqual(map.bars.map(\.mid), [90, 40, 0])
        XCTAssertEqual(map.beats, beats(entries))

        // Without a three-band waveform there is no picture, and the bars are the ones of the grid.
        let gridOnly = try XCTUnwrap(RekordboxAnalysis.map(dat: dat, twoEX: nil))
        XCTAssertNil(gridOnly.waveform)
        XCTAssertNil(RekordboxAnalysis.map(dat: dat, twoEX: file([tag("PWV6", header: u32(0), body: [1])]))?.waveform)
        XCTAssertNil(RekordboxAnalysis.map(dat: dat, twoEX: Data([1, 2, 3]))?.waveform)
        XCTAssertNil(RekordboxAnalysis.map(dat: dat, twoEX: file([waveform(low: [])]))?.waveform)
        // A map made without a picture has none, and is not the same map as one with it.
        let plain = RekordboxTrackMap(beats: map.beats, bars: map.bars)
        XCTAssertNil(plain.waveform)
        XCTAssertNotEqual(plain, map)
        XCTAssertEqual(RekordboxTrackMap(beats: map.beats, bars: map.bars, waveform: map.waveform), map)
    }

    func testAMapWithoutAWaveformHasBarsWithNoBass() throws {
        let entries = steady(12)
        let dat = file([grid(entries)])
        let map = try XCTUnwrap(RekordboxAnalysis.map(dat: dat, twoEX: nil))
        XCTAssertEqual(map.beats, beats(entries))
        XCTAssertEqual(map.bars.map(\.bass), [0, 0, 0])
        XCTAssertEqual(map.bars.map(\.firstBeat), [0, 4, 8])
        XCTAssertEqual(map.bars.map(\.part), [.breakdown, .breakdown, .breakdown])
        // A `.2EX` without a three-band waveform, or one that is not a file at all, is the same.
        XCTAssertEqual(RekordboxAnalysis.map(dat: dat, twoEX: file([tag("PWV6", header: u32(0), body: [1])])), map)
        XCTAssertEqual(RekordboxAnalysis.map(dat: dat, twoEX: Data([1, 2, 3])), map)
        XCTAssertEqual(RekordboxAnalysis.map(dat: dat, twoEX: file([waveform(low: [])])), map)
    }

    func testThereIsNoMapWithoutBeats() {
        let twoEX = file([waveform(low: columns([(900, 10)]))])
        XCTAssertNil(RekordboxAnalysis.map(dat: file([path("?/a.flac")]), twoEX: twoEX))
        XCTAssertNil(RekordboxAnalysis.map(dat: file([grid([])]), twoEX: twoEX))
        XCTAssertNil(RekordboxAnalysis.map(dat: Data(), twoEX: nil))
        XCTAssertNil(RekordboxAnalysis.map(dat: twoEX, twoEX: twoEX))
    }

    // MARK: - The library

    func testAKeyIsLowercaseLettersAndDigits() {
        XCTAssertEqual(RekordboxLibrary.key("his name is (VIP) 🅴"), "hisnameisvip")
        XCTAssertEqual(RekordboxLibrary.key("Subtronics - Bird Phone"), "subtronicsbirdphone")
        XCTAssertEqual(RekordboxLibrary.key(""), "")
        XCTAssertEqual(RekordboxLibrary.key("🅴"), "")
        XCTAssertEqual(RekordboxLibrary.key("🅴\u{FE0F} ⓐ 🎵 ♫ — _ . !?"), "")
        XCTAssertEqual(RekordboxLibrary.key("Robo Kitty (WOOLI FLIP)"), "robokittywooliflip")
        XCTAssertEqual(RekordboxLibrary.key("Track 01 [2024]"), "track012024")
        XCTAssertEqual(RekordboxLibrary.key("Ødyssey: DÉJÀ VU"), "ødysseydéjàvu", "accented letters stay")
        XCTAssertEqual(RekordboxLibrary.key("夜に駆ける 2"), "夜に駆ける2")
        // Written with a combining accent or as one character, it is the same key.
        XCTAssertEqual(RekordboxLibrary.key("Cafe\u{301}"), RekordboxLibrary.key("Café"))
        XCTAssertEqual(RekordboxLibrary.key("  A\tB\r\nC  "), "abc")
    }

    /// A library on disk: five tracks, and what must be skipped.
    private func library() throws -> URL {
        let root = temporaryRoot()
        let tracks = [
            ("c50/9d586-145c", "?/ALLEYCVT - STRANGERS.flac"),
            ("063/aaaa", "?/Tynan - his name is (VIP) (Explicit).flac"),
            ("063/bbbb", "?/Subtronics - Bird Phone.flac"),
            ("06f/cccc", "?/Artist One - Intro.mp3"),
            ("06f/dddd", "?/Artist Two - Intro (Live).mp3"),
        ]
        for (folder, name) in tracks {
            try write(file([path(name, endsWithZero: true), grid(steady(8))]), "ANLZ0000.DAT", in: root.appendingPathComponent(folder))
        }
        // Garbage, a file without a path, an empty folder, a name without a letter: all skipped.
        try write(Data([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13]), "ANLZ0000.DAT", in: root.appendingPathComponent("054/garbage"))
        try write(file([grid(steady(8))]), "ANLZ0000.DAT", in: root.appendingPathComponent("054/nopath"))
        try FileManager.default.createDirectory(at: root.appendingPathComponent("054/empty"), withIntermediateDirectories: true)
        try write(file([path("?/🅴.flac")]), "ANLZ0000.DAT", in: root.appendingPathComponent("054/nokey"))
        // Not two folders down: a file at the top, one in a group, one a level too deep, one under another name.
        try write(file([path("?/top.flac")]), "ANLZ0000.DAT", in: root)
        try write(file([path("?/group.flac")]), "ANLZ0000.DAT", in: root.appendingPathComponent("054"))
        try write(file([path("?/deep.flac")]), "ANLZ0000.DAT", in: root.appendingPathComponent("054/empty/deeper"))
        try write(file([path("?/ext.flac")]), "ANLZ0000.EXT", in: root.appendingPathComponent("054/extonly"))
        return root
    }

    private func name(_ folder: URL?) -> String? {
        folder.map { $0.deletingLastPathComponent().lastPathComponent + "/" + $0.lastPathComponent }
    }

    func testTheIndexListsEveryAnalysedTrack() throws {
        let root = try library()
        let index = RekordboxLibrary.index(root: root)
        XCTAssertEqual(
            index.map(\.key),
            ["alleycvtstrangers", "artistoneintro", "artisttwointrolive", "subtronicsbirdphone", "tynanhisnameisvipexplicit"])
        XCTAssertEqual(index.map { name($0.folder) }, ["c50/9d586-145c", "06f/cccc", "06f/dddd", "063/bbbb", "063/aaaa"])
        XCTAssertEqual(RekordboxLibrary.index(root: root).map(\.key), index.map(\.key), "the same every time")
        XCTAssertTrue(RekordboxLibrary.index(root: root.appendingPathComponent("missing")).isEmpty)
        XCTAssertTrue(RekordboxLibrary.index(root: root.appendingPathComponent("ANLZ0000.DAT")).isEmpty, "a file is no library")
    }

    func testATrackIsFoundByItsTitle() throws {
        let index = RekordboxLibrary.index(root: try library())
        XCTAssertEqual(name(RekordboxLibrary.folder(title: "his name is (VIP) 🅴", artist: "Tynan", in: index)), "063/aaaa")
        XCTAssertEqual(name(RekordboxLibrary.folder(title: "his name is (VIP) 🅴", artist: "", in: index)), "063/aaaa")
        XCTAssertEqual(name(RekordboxLibrary.folder(title: "STRANGERS", artist: "ALLEYCVT", in: index)), "c50/9d586-145c")
        XCTAssertEqual(name(RekordboxLibrary.folder(title: "Subtronics - Bird Phone", artist: "", in: index)), "063/bbbb")
        // One match by title is the answer whatever the artist says.
        XCTAssertEqual(name(RekordboxLibrary.folder(title: "strangers", artist: "Someone Else", in: index)), "c50/9d586-145c")

        // Two tracks hold "intro": the artist settles it when only one holds that too.
        XCTAssertNil(RekordboxLibrary.folder(title: "Intro", artist: "", in: index))
        XCTAssertNil(RekordboxLibrary.folder(title: "Intro", artist: "🅴", in: index))
        XCTAssertNil(RekordboxLibrary.folder(title: "Intro", artist: "Artist", in: index), "both hold it")
        XCTAssertNil(RekordboxLibrary.folder(title: "Intro", artist: "Nobody", in: index), "neither holds it")
        XCTAssertEqual(name(RekordboxLibrary.folder(title: "Intro", artist: "Artist One", in: index)), "06f/cccc")
        XCTAssertEqual(name(RekordboxLibrary.folder(title: "Intro", artist: "Artist Two", in: index)), "06f/dddd")
        XCTAssertEqual(name(RekordboxLibrary.folder(title: "Intro (Live)", artist: "", in: index)), "06f/dddd")

        XCTAssertNil(RekordboxLibrary.folder(title: "", artist: "Tynan", in: index), "an empty title")
        XCTAssertNil(RekordboxLibrary.folder(title: "🅴 — !", artist: "Tynan", in: index), "a title without a letter")
        XCTAssertNil(RekordboxLibrary.folder(title: "Not In The Library", artist: "Tynan", in: index))
        XCTAssertNil(RekordboxLibrary.folder(title: "STRANGERS", artist: "ALLEYCVT", in: []))
        // The skipped folders are not found.
        for title in ["top", "group", "deep", "ext"] {
            XCTAssertNil(RekordboxLibrary.folder(title: title, artist: "", in: index), title)
        }
    }

    func testTheFolderOfAnAnalysisPath() {
        XCTAssertEqual(RekordboxLibrary.folder(ofAnalysisPath: "/a/b/ANLZ0000.DAT")?.path, "/a/b")
        XCTAssertEqual(RekordboxLibrary.folder(ofAnalysisPath: "/a/b/ANLZ0000.DAT")?.isFileURL, true)
        let real = "/Users/dj/Library/Pioneer/rekordbox/share/PIONEER/USBANLZ/c50/9d586-145c-45a2-a401-710db3fec385/ANLZ0000.DAT"
        XCTAssertEqual(
            RekordboxLibrary.folder(ofAnalysisPath: real)?.path,
            "/Users/dj/Library/Pioneer/rekordbox/share/PIONEER/USBANLZ/c50/9d586-145c-45a2-a401-710db3fec385")
        XCTAssertNil(RekordboxLibrary.folder(ofAnalysisPath: ""))
        XCTAssertTrue(RekordboxLibrary.defaultRoot().path.hasSuffix("/Library/Pioneer/rekordbox/share/PIONEER/USBANLZ"))
    }

    func testLoadingAFolderGivesTheMapOfItsFiles() throws {
        let root = temporaryRoot()
        let dat = file([path("?/a.flac"), grid(steady(12))])
        let twoEX = file([waveform(low: columns([(300, 10), (300, 100), (300, 40)]))])
        let whole = root.appendingPathComponent("c50/whole")
        try write(dat, "ANLZ0000.DAT", in: whole)
        try write(twoEX, "ANLZ0000.2EX", in: whole)
        let loaded = try XCTUnwrap(RekordboxLibrary.load(folder: whole))
        XCTAssertEqual(loaded, RekordboxAnalysis.map(dat: dat, twoEX: twoEX))
        XCTAssertEqual(loaded.bars.map(\.bass), [10, 100, 40])
        XCTAssertEqual(loaded.beats.count, 12)

        // Without the `.2EX` the bars have no bass; without the `.DAT`, or without beats in it, there is no map.
        let gridOnly = root.appendingPathComponent("c50/gridonly")
        try write(dat, "ANLZ0000.DAT", in: gridOnly)
        XCTAssertEqual(RekordboxLibrary.load(folder: gridOnly), RekordboxAnalysis.map(dat: dat, twoEX: nil))
        XCTAssertEqual(RekordboxLibrary.load(folder: gridOnly)?.bars.map(\.bass), [0, 0, 0])
        let waveformOnly = root.appendingPathComponent("c50/waveformonly")
        try write(twoEX, "ANLZ0000.2EX", in: waveformOnly)
        XCTAssertNil(RekordboxLibrary.load(folder: waveformOnly))
        let noBeats = root.appendingPathComponent("c50/nobeats")
        try write(file([path("?/a.flac")]), "ANLZ0000.DAT", in: noBeats)
        XCTAssertNil(RekordboxLibrary.load(folder: noBeats))
        XCTAssertNil(RekordboxLibrary.load(folder: root.appendingPathComponent("missing")))

        // The folder an analysis path names loads the same map.
        let viaPath = try XCTUnwrap(RekordboxLibrary.folder(ofAnalysisPath: whole.appendingPathComponent("ANLZ0000.DAT").path))
        XCTAssertEqual(RekordboxLibrary.load(folder: viaPath), loaded)
    }
}
