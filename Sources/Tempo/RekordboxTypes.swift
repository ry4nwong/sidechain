import Foundation

// What Sidechain reads from rekordbox: the beat grid and the bars of a track (from its analysis files on
// disk) and what a deck is doing right now (from rekordbox's memory). The types here are shared by
// the parser (`RekordboxAnalysis`), the rule that names the bars (`RekordboxSections`), the follower
// (`RekordboxFollower`) and the app's memory reader. Pure values; nothing here touches rekordbox.

/// The part of a track a bar belongs to, as Sidechain plays it.
public enum TrackPart: Int, Sendable, CaseIterable, Equatable {
    case breakdown, build, drop
}

/// One beat of rekordbox's beat grid.
public struct RekordboxBeat: Equatable, Sendable {
    /// Where the beat falls in its bar, 1...4. Beat 1 starts a bar.
    public var numberInBar: Int
    /// The grid's tempo at this beat (the track's own tempo, before the pitch fader).
    public var bpm: Double
    /// Milliseconds from the start of the track at normal speed.
    public var timeMs: Double

    public init(numberInBar: Int, bpm: Double, timeMs: Double) {
        self.numberInBar = numberInBar
        self.bpm = bpm
        self.timeMs = timeMs
    }
}

/// One bar of a track: from a beat numbered 1 to the next one.
public struct RekordboxBar: Equatable, Sendable {
    /// Index into `RekordboxTrackMap.beats` of the bar's beat 1.
    public var firstBeat: Int
    public var startMs: Double
    public var endMs: Double
    /// The mean of the low band of rekordbox's stored waveform over the bar, 0...255. 0 for a
    /// track without that waveform.
    public var bass: Double
    /// The mean of the mid band over the bar, 0...255: the body of the sound (leads, the growl of a
    /// bass line, most of a drum kit). 0 for a track without that waveform.
    public var mid: Double
    /// What Sidechain plays for the bar (`RekordboxSections`). Breakdown until the rule has run.
    public var part: TrackPart

    public init(firstBeat: Int, startMs: Double, endMs: Double, bass: Double, mid: Double = 0, part: TrackPart = .breakdown) {
        self.firstBeat = firstBeat
        self.startMs = startMs
        self.endMs = endMs
        self.bass = bass
        self.mid = mid
        self.part = part
    }
}

/// A track's waveform, thinned out for drawing: `columnsPerSecond` columns a second, each the
/// loudest of the columns it stands for. The three bands have the same number of columns, each
/// 0...255. Only for the screen: the bars and their parts are made from every column of the file.
public struct RekordboxWaveform: Equatable, Sendable {
    /// The bass.
    public var low: [UInt8]
    /// The body of the sound.
    public var mid: [UInt8]
    /// The top end: hats, cymbals, air.
    public var high: [UInt8]
    public var columnsPerSecond: Double

    public init(low: [UInt8], mid: [UInt8], high: [UInt8], columnsPerSecond: Double) {
        self.low = low
        self.mid = mid
        self.high = high
        self.columnsPerSecond = columnsPerSecond
    }

    /// How long the waveform is, in milliseconds of the track; 0 without a column or without a rate.
    public var durationMs: Double {
        low.isEmpty || !columnsPerSecond.isFinite || columnsPerSecond <= 0 ? 0 : Double(low.count) / columnsPerSecond * 1000
    }
}

/// A track as rekordbox analysed it: every beat, and every bar with its bass and its part.
/// `beats` ascend by `timeMs`; `bars` ascend by `startMs`. Either may be empty.
public struct RekordboxTrackMap: Equatable, Sendable {
    public var beats: [RekordboxBeat]
    public var bars: [RekordboxBar]
    /// The track's waveform for the screen; nil for a track without one.
    public var waveform: RekordboxWaveform?

    public init(beats: [RekordboxBeat], bars: [RekordboxBar], waveform: RekordboxWaveform? = nil) {
        self.beats = beats
        self.bars = bars
        self.waveform = waveform
    }

    /// Where `ms` is on the beat grid, counted in beats from the first one: 0 on the first beat, 1.5
    /// halfway between the second and the third. Before the first beat the first beat's tempo runs
    /// backwards (negative values); after the last one its tempo runs on. nil without beats or for a
    /// time that is not a number.
    public func beatPosition(atMs ms: Double) -> Double? {
        guard let first = beats.first, let last = beats.last, ms.isFinite else { return nil }
        if ms <= first.timeMs { return (ms - first.timeMs) / Self.beatLengthMs(first.bpm) }
        if ms >= last.timeMs { return Double(beats.count - 1) + (ms - last.timeMs) / Self.beatLengthMs(last.bpm) }
        // The last beat at or before `ms`.
        var low = 0
        var high = beats.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if beats[middle].timeMs <= ms { low = middle } else { high = middle - 1 }
        }
        let length = beats[low + 1].timeMs - beats[low].timeMs
        return Double(low) + (length > 0 ? (ms - beats[low].timeMs) / length : 0)
    }

    /// Index of the bar `ms` falls in: the last bar that starts at or before it. nil before the
    /// first bar, without bars, and for a time that is not a number. A time after the last bar's end
    /// is still the last bar.
    public func barIndex(atMs ms: Double) -> Int? {
        guard !bars.isEmpty, ms.isFinite, ms >= bars[0].startMs else { return nil }
        var low = 0
        var high = bars.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if bars[middle].startMs <= ms { low = middle } else { high = middle - 1 }
        }
        return low
    }

    /// How many bars from bar `index` until a bar with another part starts: 1 when the next bar
    /// already differs. nil when the part stays to the end, and for an index outside the bars.
    public func barsUntilPartChanges(from index: Int) -> Int? {
        guard bars.indices.contains(index) else { return nil }
        let part = bars[index].part
        guard let next = bars[(index + 1)...].firstIndex(where: { $0.part != part }) else { return nil }
        return next - index
    }

    /// One beat at `bpm` in milliseconds; a tempo that is not a positive number counts as 120.
    static func beatLengthMs(_ bpm: Double) -> Double {
        60_000 / (bpm.isFinite && bpm > 0 ? bpm : 120)
    }
}

/// What one deck of rekordbox is doing, as read from its memory.
public struct RekordboxDeck: Equatable, Sendable {
    /// rekordbox counts the playback position in samples at this rate, whatever the file's own rate.
    public static let positionSamplesPerSecond = 44_100.0

    /// The deck's tempo now, pitch fader included. 0 for an empty deck.
    public var bpm: Double
    /// The playback position in the track (`positionSamplesPerSecond`).
    public var positionSamples: Int64
    /// The track's title and artist as rekordbox shows them; empty for an empty deck.
    public var title: String
    public var artist: String
    /// Full path of the track's `ANLZ0000.DAT`; empty when rekordbox has not filled it in (a track
    /// loaded before its analysis finished).
    public var analysisPath: String

    public init(bpm: Double, positionSamples: Int64, title: String, artist: String, analysisPath: String) {
        self.bpm = bpm
        self.positionSamples = positionSamples
        self.title = title
        self.artist = artist
        self.analysisPath = analysisPath
    }

    /// The playback position in milliseconds of the track.
    public var positionMs: Double { Double(positionSamples) / Self.positionSamplesPerSecond * 1000 }
    /// Nothing is loaded.
    public var isEmpty: Bool { title.isEmpty && analysisPath.isEmpty && bpm == 0 }
}

/// One reading of rekordbox: its decks and which one is the master.
public struct RekordboxReading: Equatable, Sendable {
    /// Index into `decks` of the master deck (0 = deck 1).
    public var masterDeck: Int
    public var decks: [RekordboxDeck]

    public init(masterDeck: Int, decks: [RekordboxDeck]) {
        self.masterDeck = masterDeck
        self.decks = decks
    }

    /// The master deck; nil when the index names no deck that was read.
    public var master: RekordboxDeck? { decks.indices.contains(masterDeck) ? decks[masterDeck] : nil }
}

/// Where one version of rekordbox keeps what Sidechain reads, as chains of offsets from the address the
/// program is loaded at. A chain is followed like this: start at the load address; for every offset
/// but the last, add it and read the 8-byte pointer found there; add the last offset: that is the
/// address of the value.
///
/// The numbers for rekordbox 7.2.18 on Apple silicon are from the rkbx_link project
/// (github.com/grufkork/rkbx_link, `data/offsets-macos`) and were checked on a real installation.
/// The ones for the Intel build of the same version were found on an Intel Mac by searching
/// rekordbox's own data for the starting addresses of the same chains: only those three addresses
/// differ, every step after them is the same.
///
/// Four decks are listed. Decks 1 and 2 were read on real installations of both builds. Decks 3 and
/// 4 follow the same table one and two slots further on, as rkbx_link lists them for Apple silicon;
/// on Intel they are the same steps from the Intel addresses, not yet seen on a real one. A deck
/// whose chain cannot be followed reads as an empty deck, so a wrong step there cannot disturb the
/// other decks.
public struct RekordboxOffsets: Equatable, Sendable {
    /// "7.2.18": the start of rekordbox's `CFBundleShortVersionString` (which reads "7.2.18.0311").
    public var version: String
    /// "arm64" or "x86_64".
    public var architecture: String
    /// To the master deck's index: one byte, 0 = deck 1.
    public var masterDeck: [UInt64]
    /// To a deck's tempo (a 32-bit float) and position (a 64-bit integer, samples), one chain per deck.
    public var tempo: [[UInt64]]
    public var position: [[UInt64]]
    /// To a deck's track text: UTF-8, zero-terminated, three lines "Title: …", "Artist: …", "Album: …".
    public var trackText: [[UInt64]]
    /// To the path of a deck's `ANLZ0000.DAT`: UTF-8, zero-terminated.
    public var analysisPath: [[UInt64]]

    public init(
        version: String, architecture: String, masterDeck: [UInt64], tempo: [[UInt64]], position: [[UInt64]],
        trackText: [[UInt64]], analysisPath: [[UInt64]]
    ) {
        self.version = version
        self.architecture = architecture
        self.masterDeck = masterDeck
        self.tempo = tempo
        self.position = position
        self.trackText = trackText
        self.analysisPath = analysisPath
    }

    /// How many decks these offsets cover.
    public var deckCount: Int { min(tempo.count, position.count, trackText.count, analysisPath.count) }

    /// Every version Sidechain can read.
    public static let known: [RekordboxOffsets] = [
        RekordboxOffsets(
            version: "7.2.18", architecture: "arm64",
            masterDeck: [0x4EF7128, 0x20, 0x278, 0x124],
            tempo: [
                [0x4EB1588, 0x0, 0x2C8, 0x188], [0x4EB1588, 0x8, 0x2C8, 0x188], [0x4EB1588, 0x10, 0x2C8, 0x188],
                [0x4EB1588, 0x18, 0x2C8, 0x188],
            ],
            position: [
                [0x4EB1588, 0x0, 0x2C8, 0x120], [0x4EB1588, 0x8, 0x2C8, 0x120], [0x4EB1588, 0x10, 0x2C8, 0x120],
                [0x4EB1588, 0x18, 0x2C8, 0x120],
            ],
            trackText: [
                [0x4EB1588, 0x0, 0x270, 0x38, 0x88, 0x28, 0xF0, 0x6],
                [0x4EB1588, 0x8, 0x270, 0x38, 0x70, 0x28, 0xF0, 0x6],
                [0x4EB1588, 0x10, 0x270, 0x38, 0x48, 0x28, 0xF0, 0x6],
                [0x4EB1588, 0x18, 0x270, 0x38, 0x48, 0x28, 0xF0, 0x6],
            ],
            analysisPath: [
                [0x4EF7B58, 0x8, 0x3F0, 0x0], [0x4EF7B58, 0x10, 0x3F0, 0x0], [0x4EF7B58, 0x18, 0x3F0, 0x0], [0x4EF7B58, 0x20, 0x3F0, 0x0],
            ]),
        RekordboxOffsets(
            version: "7.2.18", architecture: "x86_64",
            masterDeck: [0x53710A8, 0x20, 0x278, 0x124],
            tempo: [
                [0x532AD90, 0x0, 0x2C8, 0x188], [0x532AD90, 0x8, 0x2C8, 0x188], [0x532AD90, 0x10, 0x2C8, 0x188],
                [0x532AD90, 0x18, 0x2C8, 0x188],
            ],
            position: [
                [0x532AD90, 0x0, 0x2C8, 0x120], [0x532AD90, 0x8, 0x2C8, 0x120], [0x532AD90, 0x10, 0x2C8, 0x120],
                [0x532AD90, 0x18, 0x2C8, 0x120],
            ],
            trackText: [
                [0x532AD90, 0x0, 0x270, 0x38, 0x88, 0x28, 0xF0, 0x6],
                [0x532AD90, 0x8, 0x270, 0x38, 0x70, 0x28, 0xF0, 0x6],
                [0x532AD90, 0x10, 0x270, 0x38, 0x48, 0x28, 0xF0, 0x6],
                [0x532AD90, 0x18, 0x270, 0x38, 0x48, 0x28, 0xF0, 0x6],
            ],
            analysisPath: [
                [0x5371AE8, 0x8, 0x3F0, 0x0], [0x5371AE8, 0x10, 0x3F0, 0x0], [0x5371AE8, 0x18, 0x3F0, 0x0], [0x5371AE8, 0x20, 0x3F0, 0x0],
            ]),
    ]

    /// The offsets for a rekordbox whose version string starts with a known version, on this
    /// architecture; nil when Sidechain cannot read that one.
    public static func find(version: String, architecture: String) -> RekordboxOffsets? {
        known.first { $0.architecture == architecture && (version == $0.version || version.hasPrefix($0.version + ".")) }
    }

    /// Whether any architecture of this version can be read.
    public static func knows(version: String) -> Bool {
        known.contains { version == $0.version || version.hasPrefix($0.version + ".") }
    }

    /// The architecture of a program from the first 16 bytes it is loaded with (its Mach-O header,
    /// as stored in memory: little-endian on every Mac): "arm64" or "x86_64". nil when the bytes are
    /// not the header of a 64-bit executable for one of the two, which is also what the image list
    /// of a program running under Rosetta begins with (its first image is Rosetta's own).
    ///
    /// The offsets depend on which half of rekordbox runs, not on how Sidechain itself was built: an
    /// Intel build of Sidechain running under Rosetta reads an Apple silicon rekordbox with the
    /// "arm64" offsets.
    public static func architecture(ofMachHeader bytes: [UInt8]) -> String? {
        guard bytes.count >= 16 else { return nil }
        func word(_ at: Int) -> UInt32 {
            UInt32(bytes[at]) | UInt32(bytes[at + 1]) << 8 | UInt32(bytes[at + 2]) << 16 | UInt32(bytes[at + 3]) << 24
        }
        // MH_MAGIC_64, and MH_EXECUTE: the program itself, not a library or a loader.
        guard word(0) == 0xFEED_FACF, word(12) == 2 else { return nil }
        switch word(4) {
        case 0x0100_000C: return "arm64"
        case 0x0100_0007: return "x86_64"
        default: return nil
        }
    }

    /// Title and artist out of a deck's track text ("Title: A\nArtist: B\nAlbum: C"). Lines without
    /// their label are ignored; missing ones are empty.
    public static func titleAndArtist(fromTrackText text: String) -> (title: String, artist: String) {
        var title = ""
        var artist = ""
        for line in text.split(whereSeparator: \.isNewline) {
            if line.hasPrefix("Title: ") { title = String(line.dropFirst(7)).trimmingCharacters(in: .whitespaces) }
            if line.hasPrefix("Artist: ") { artist = String(line.dropFirst(8)).trimmingCharacters(in: .whitespaces) }
        }
        return (title, artist)
    }
}
