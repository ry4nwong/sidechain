import Foundation

// rekordbox keeps what it analysed of a track in one folder per track, in files named
// `ANLZ0000.DAT`, `ANLZ0000.EXT` and `ANLZ0000.2EX`. This file reads the two Sidechain needs (the beat
// grid and the track's file name out of the `.DAT`, the bass out of the `.2EX`) and finds a track's
// folder in the library on disk. Nothing here writes, caches or keeps state: the app decides when
// to read.
//
// The layout, all numbers big-endian:
// - File: "PMAI", then the length of the file's header (32 bits, at 4) and of the file (at 8).
//   Tags follow from the end of the header.
// - Tag: four ASCII letters, then the length of the tag's header (32 bits, at 4) and of the whole
//   tag (at 8). The next tag starts where this one ends.
// - `PQTZ`, the beat grid: the number of beats at 20; from the end of the header one entry of
//   8 bytes per beat: its number in the bar (16 bits, 1...4), its tempo × 100 (16 bits) and its
//   time in milliseconds (32 bits).
// - `PPTH`, the track's path: its length in bytes at 12, then the path in UTF-16, which may end
//   with a zero. For a track of the local collection only the file name at its end is real.
// - `PWV7`, the three-band waveform: bytes per entry at 12 (3), the number of entries at 16,
//   entries per second at 20 (16 bits, 150); from the end of the header one entry per column:
//   mid band, high band, low band (the bass), each 0...255.
// The section names in the `.EXT` (`PSSI`) are not read: they are wrong for the music Sidechain is used with.

/// Reads rekordbox's analysis files. Tolerant: data that is too short, is not an analysis file or
/// holds a tag that runs past its end gives "nothing" (an empty list or nil), never a crash.
public enum RekordboxAnalysis {
    /// How many columns a second rekordbox's three-band waveform has when the file does not say.
    static let defaultColumnsPerSecond = 150.0

    /// The beat grid of an `ANLZ0000.DAT` (`PQTZ`). Empty when there is none.
    ///
    /// The list ends before an entry that cannot be right: a number outside 1...4, a tempo of 0 or
    /// a time before the beat ahead of it.
    public static func beats(dat: Data) -> [RekordboxBeat] {
        let bytes = AnalysisBytes(data: dat)
        guard let tag = bytes.firstTag("PQTZ"), tag.headerLength >= 24, tag.headerLength <= tag.length,
            let declared = bytes.u32(tag.start + 20)
        else { return [] }
        let count = min(declared, (tag.length - tag.headerLength) / 8)
        var beats: [RekordboxBeat] = []
        beats.reserveCapacity(count)
        var previousTime = 0
        for index in 0..<count {
            let entry = tag.start + tag.headerLength + index * 8
            guard let number = bytes.u16(entry), let tempo = bytes.u16(entry + 2), let time = bytes.u32(entry + 4),
                (1...4).contains(number), tempo > 0, time >= previousTime
            else { break }
            beats.append(RekordboxBeat(numberInBar: number, bpm: Double(tempo) / 100, timeMs: Double(time)))
            previousTime = time
        }
        return beats
    }

    /// The track's file name out of an `ANLZ0000.DAT` (`PPTH`): the last path component, nil without one.
    public static func fileName(dat: Data) -> String? {
        let bytes = AnalysisBytes(data: dat)
        guard let tag = bytes.firstTag("PPTH"), tag.length >= 16, let declared = bytes.u32(tag.start + 12) else { return nil }
        let unitCount = min(declared, tag.length - 16) / 2
        var units: [UInt16] = []
        units.reserveCapacity(unitCount)
        for index in 0..<unitCount {
            guard let unit = bytes.u16(tag.start + 16 + index * 2) else { break }
            units.append(UInt16(unit))
        }
        while units.last == 0 { units.removeLast() }
        let path = String(decoding: units, as: UTF16.self)
        guard let name = path.split(separator: "/", omittingEmptySubsequences: false).last, !name.isEmpty else { return nil }
        return String(name)
    }

    /// The low band of an `ANLZ0000.2EX` (`PWV7`) and how many columns make a second; nil without one.
    public static func lowBand(twoEX: Data) -> (values: [UInt8], perSecond: Double)? {
        bands(twoEX: twoEX).map { ($0.low, $0.perSecond) }
    }

    /// The low and the mid band of an `ANLZ0000.2EX` (`PWV7`), column by column, and how many columns
    /// make a second; nil without one. The two have the same length.
    public static func bands(twoEX: Data) -> (low: [UInt8], mid: [UInt8], perSecond: Double)? {
        let bytes = AnalysisBytes(data: twoEX)
        guard let tag = bytes.firstTag("PWV7"), tag.headerLength >= 24, tag.headerLength <= tag.length,
            let entrySize = bytes.u32(tag.start + 12), entrySize == 3,
            let declared = bytes.u32(tag.start + 16), let rate = bytes.u16(tag.start + 20)
        else { return nil }
        let count = min(declared, (tag.length - tag.headerLength) / 3)
        var low: [UInt8] = []
        var mid: [UInt8] = []
        low.reserveCapacity(count)
        mid.reserveCapacity(count)
        for index in 0..<count {
            // Mid, high, low: the mids are the first byte of an entry, the bass the third.
            let entry = tag.start + tag.headerLength + index * 3
            guard let first = bytes.byte(entry), let third = bytes.byte(entry + 2) else { break }
            mid.append(UInt8(first))
            low.append(UInt8(third))
        }
        return (low, mid, rate == 0 ? defaultColumnsPerSecond : Double(rate))
    }

    /// Columns a second of the thinned waveform: 10, so five minutes are 3000 columns.
    public static let pictureColumnsPerSecond = 10.0

    /// The three bands of an `ANLZ0000.2EX` (`PWV7`), thinned out for drawing; nil without a readable
    /// one, and for one that holds no column. Same bounds checks as `bands(twoEX:)`.
    ///
    /// The file's columns are taken in groups of `rate / pictureColumnsPerSecond`, rounded, at least
    /// one (15 at rekordbox's 150 columns a second). A column of the result is the loudest of its
    /// group, band by band; a last group that is short still gives a column.
    public static func waveform(twoEX: Data) -> RekordboxWaveform? {
        let bytes = AnalysisBytes(data: twoEX)
        guard let tag = bytes.firstTag("PWV7"), tag.headerLength >= 24, tag.headerLength <= tag.length,
            let entrySize = bytes.u32(tag.start + 12), entrySize == 3,
            let declared = bytes.u32(tag.start + 16), let declaredRate = bytes.u16(tag.start + 20)
        else { return nil }
        let count = min(declared, (tag.length - tag.headerLength) / 3)
        let rate = declaredRate == 0 ? defaultColumnsPerSecond : Double(declaredRate)
        let group = max(1, Int((rate / pictureColumnsPerSecond).rounded()))
        var low: [UInt8] = []
        var mid: [UInt8] = []
        var high: [UInt8] = []
        let columns = (count + group - 1) / group
        low.reserveCapacity(columns)
        mid.reserveCapacity(columns)
        high.reserveCapacity(columns)
        // The loudest of the group that is being read, and how many columns of it were read.
        var peak = (low: 0, mid: 0, high: 0)
        var held = 0
        func closeGroup() {
            low.append(UInt8(peak.low))
            mid.append(UInt8(peak.mid))
            high.append(UInt8(peak.high))
            peak = (0, 0, 0)
            held = 0
        }
        for index in 0..<count {
            // Mid, high, low: the order of the three bytes of an entry.
            let entry = tag.start + tag.headerLength + index * 3
            guard let first = bytes.byte(entry), let second = bytes.byte(entry + 1), let third = bytes.byte(entry + 2) else { break }
            peak = (max(peak.low, third), max(peak.mid, first), max(peak.high, second))
            held += 1
            if held == group { closeGroup() }
        }
        if held > 0 { closeGroup() }
        guard !low.isEmpty else { return nil }
        return RekordboxWaveform(low: low, mid: mid, high: high, columnsPerSecond: rate / Double(group))
    }

    /// The bars of a grid with the bass of each (all parts `.breakdown`).
    ///
    /// A bar starts at every beat numbered 1 and runs to the next one; the last bar runs to the last
    /// beat of the grid. Beats before the first "1" belong to no bar. The bass of a bar is the mean
    /// of `low` over the bar's columns, from `startMs * perSecond / 1000` up to (not including)
    /// `endMs * perSecond / 1000`, both rounded down. A bar without a column is left out: one of no
    /// length (a grid that ends on a beat 1 gives one) and one that lies beyond the waveform. A bar
    /// the waveform ends in keeps the mean of the columns there are.
    ///
    /// With `low` empty there is no waveform to lie beyond: every bar that has a length is returned
    /// with bass 0, so a track has the same bars with and without its waveform.
    ///
    /// `mid` is the mid band of the same waveform: the mean over the same columns is the bar's
    /// `mid`, 0 where `mid` has no column of the bar (and for a `mid` that is left out).
    public static func bars(beats: [RekordboxBeat], low: [UInt8], mid: [UInt8] = [], perSecond: Double) -> [RekordboxBar] {
        guard let lastBeat = beats.indices.last else { return [] }
        let starts = beats.indices.filter { beats[$0].numberInBar == 1 }
        let rate = perSecond.isFinite && perSecond > 0 ? perSecond : defaultColumnsPerSecond
        var bars: [RekordboxBar] = []
        bars.reserveCapacity(starts.count)
        for (position, first) in starts.enumerated() {
            let end = position + 1 < starts.count ? starts[position + 1] : lastBeat
            let startMs = beats[first].timeMs
            let endMs = beats[end].timeMs
            guard let from = column(atMs: startMs, perSecond: rate), let to = column(atMs: endMs, perSecond: rate), from < to
            else { continue }
            if low.isEmpty {
                bars.append(RekordboxBar(firstBeat: first, startMs: startMs, endMs: endMs, bass: 0))
                continue
            }
            let lower = min(from, low.count)
            let upper = min(to, low.count)
            guard lower < upper else { continue }
            var sum = 0
            for index in lower..<upper { sum += Int(low[index]) }
            let middle = min(upper, mid.count)
            var midSum = 0
            if lower < middle { for index in lower..<middle { midSum += Int(mid[index]) } }
            bars.append(
                RekordboxBar(
                    firstBeat: first, startMs: startMs, endMs: endMs, bass: Double(sum) / Double(upper - lower),
                    mid: lower < middle ? Double(midSum) / Double(middle - lower) : 0))
        }
        return bars
    }

    /// Beats and bars of a track, and its waveform for the screen. nil when the `.DAT` holds no beat.
    /// Without a waveform the bars are still made from the grid, each with bass 0. Parts are all
    /// `.breakdown`.
    public static func map(dat: Data, twoEX: Data?) -> RekordboxTrackMap? {
        let grid = beats(dat: dat)
        guard !grid.isEmpty else { return nil }
        let waveform = twoEX.flatMap { bands(twoEX: $0) }
        let perSecond = waveform?.perSecond ?? defaultColumnsPerSecond
        return RekordboxTrackMap(
            beats: grid, bars: bars(beats: grid, low: waveform?.low ?? [], mid: waveform?.mid ?? [], perSecond: perSecond),
            waveform: twoEX.flatMap { Self.waveform(twoEX: $0) })
    }

    /// The waveform column a time falls in, rounded down; a time before the start counts as the
    /// start. nil for a time that is not a number or lies beyond any waveform.
    private static func column(atMs ms: Double, perSecond: Double) -> Int? {
        let value = ms * perSecond / 1000
        guard value.isFinite, value < 1e15 else { return nil }
        return Int(max(0, value))
    }
}

/// Finds a track's analysis folder in rekordbox's library on disk.
public enum RekordboxLibrary {
    static let datName = "ANLZ0000.DAT"
    static let twoEXName = "ANLZ0000.2EX"

    /// `~/Library/Pioneer/rekordbox/share/PIONEER/USBANLZ`.
    public static func defaultRoot() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Pioneer/rekordbox/share/PIONEER/USBANLZ", isDirectory: true)
    }

    /// Lowercased, letters and digits only: "his name is (VIP) 🅴" → "hisnameisvip".
    ///
    /// Letters and digits of any script are kept, so accented titles still match. Spaces,
    /// punctuation, symbols and emoji are dropped, and so are the letters in a box or a circle that
    /// Unicode counts as symbols (the "🅴" rekordbox shows for "Explicit").
    public static func key(_ text: String) -> String {
        String(text.lowercased().filter(isLetterOrDigit))
    }

    /// One entry per analysed track under `root` (`root/*/*/ANLZ0000.DAT`): the key of its file name
    /// without the extension, and its folder. Unreadable folders are skipped, and so is a track
    /// whose file name has no letter or digit. Sorted by key.
    public static func index(root: URL) -> [(key: String, folder: URL)] {
        var entries: [(key: String, folder: URL)] = []
        for group in contents(of: root) {
            for folder in contents(of: group) {
                // Mapped: only the start of the file, where the path is, is actually read.
                guard let dat = try? Data(contentsOf: folder.appendingPathComponent(datName), options: .mappedIfSafe),
                    let name = RekordboxAnalysis.fileName(dat: dat)
                else { continue }
                let trackKey = key((name as NSString).deletingPathExtension)
                if !trackKey.isEmpty { entries.append((trackKey, folder)) }
            }
        }
        return entries.sorted { ($0.key, $0.folder.path) < ($1.key, $1.folder.path) }
    }

    /// The folder of the track with this title: the one entry whose key contains `key(title)`.
    /// With several, the one among them whose key also contains `key(artist)`. nil for an empty
    /// title key, for no match, and when it stays ambiguous.
    public static func folder(title: String, artist: String, in index: [(key: String, folder: URL)]) -> URL? {
        let titleKey = key(title)
        guard !titleKey.isEmpty else { return nil }
        let byTitle = index.filter { $0.key.contains(titleKey) }
        if byTitle.count == 1 { return byTitle[0].folder }
        let artistKey = key(artist)
        guard !artistKey.isEmpty else { return nil }
        let byArtist = byTitle.filter { $0.key.contains(artistKey) }
        return byArtist.count == 1 ? byArtist[0].folder : nil
    }

    /// The folder a path of an `ANLZ0000.DAT` (from rekordbox's memory) lies in; nil for an empty path.
    public static func folder(ofAnalysisPath path: String) -> URL? {
        path.isEmpty ? nil : URL(fileURLWithPath: path).deletingLastPathComponent()
    }

    /// Reads `ANLZ0000.DAT` and `ANLZ0000.2EX` of a folder into a map (`RekordboxAnalysis.map`).
    public static func load(folder: URL) -> RekordboxTrackMap? {
        guard let dat = try? Data(contentsOf: folder.appendingPathComponent(datName)) else { return nil }
        return RekordboxAnalysis.map(dat: dat, twoEX: try? Data(contentsOf: folder.appendingPathComponent(twoEXName)))
    }

    /// What a folder holds; nothing for a file and for a folder that cannot be read.
    private static func contents(of folder: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
    }

    /// A letter or a digit by Unicode's general category of the character's first scalar.
    /// (`Character.isLetter` will not do: it is also true for symbols such as "🅴" and "ⓐ".)
    private static func isLetterOrDigit(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first else { return false }
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter: return true
        case .decimalNumber, .letterNumber, .otherNumber: return true
        default: return false
        }
    }
}

/// Bounds-checked big-endian reads of an analysis file. Offsets count from the data's first byte,
/// wherever the `Data` itself starts (a slice does not start at 0).
private struct AnalysisBytes {
    let data: Data

    func byte(_ offset: Int) -> Int? {
        guard offset >= 0, offset < data.count else { return nil }
        return Int(data[data.startIndex + offset])
    }

    func u16(_ offset: Int) -> Int? {
        guard let high = byte(offset), let low = byte(offset + 1) else { return nil }
        return high << 8 | low
    }

    func u32(_ offset: Int) -> Int? {
        guard let high = u16(offset), let low = u16(offset + 2) else { return nil }
        return high << 16 | low
    }

    /// The bytes at `offset` are these.
    func has(_ expected: [UInt8], at offset: Int) -> Bool {
        expected.indices.allSatisfy { byte(offset + $0) == Int(expected[$0]) }
    }

    /// The first tag with this four-letter code. nil when the data is not an analysis file, when
    /// there is no such tag, and when a tag before it cannot be right (shorter than its own 12
    /// bytes of code and lengths, or running past the end of the data).
    func firstTag(_ code: String) -> AnalysisTag? {
        let wanted = Array(code.utf8)
        guard has(Array("PMAI".utf8), at: 0), let fileHeader = u32(4), fileHeader >= 12 else { return nil }
        var start = fileHeader
        while data.count - start >= 12 {
            guard let headerLength = u32(start + 4), let length = u32(start + 8), length >= 12, length <= data.count - start
            else { return nil }
            if has(wanted, at: start) { return AnalysisTag(start: start, headerLength: headerLength, length: length) }
            start += length
        }
        return nil
    }
}

/// Where a tag is in an analysis file.
private struct AnalysisTag {
    /// Offset of the tag's code from the start of the file.
    let start: Int
    /// Length of the tag's header: its entries start this far in.
    let headerLength: Int
    /// Length of the whole tag, header included.
    let length: Int
}
