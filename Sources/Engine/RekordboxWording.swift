import Foundation
import SidechainTempo

/// What the rekordbox beat source is doing, for the screen.
public enum RekordboxStatus: Equatable, Sendable {
    /// rekordbox is not the beat source.
    case off
    /// rekordbox is not open on this Mac.
    case notRunning
    /// A rekordbox whose memory Sidechain does not know; the value is its version ("7.3.0.0379").
    case unknownVersion(String)
    /// macOS does not let Sidechain read rekordbox: rekordbox was not re-signed, or this is not the built app.
    case notReadable
    /// Nothing is loaded on the master deck.
    case noTrack
    /// A track is on the master deck, but its analysis files were not found.
    case noAnalysis(title: String)
    /// The master deck's track is followed.
    case following(Info)

    public struct Info: Equatable, Sendable {
        public var title: String
        public var artist: String
        /// The deck's tempo, to a tenth of a BPM.
        public var bpm: Double
        /// The playhead moves.
        public var playing: Bool
        /// The bar that plays, 1-based, and the beat in it, 1...4.
        public var bar: Int?
        public var beatInBar: Int?
        public var part: TrackPart?
        /// Bars until the part changes, and the part that comes then.
        public var barsToNextPart: Int?
        public var nextPart: TrackPart?

        public init(
            title: String, artist: String, bpm: Double, playing: Bool, bar: Int? = nil, beatInBar: Int? = nil,
            part: TrackPart? = nil, barsToNextPart: Int? = nil, nextPart: TrackPart? = nil
        ) {
            self.title = title
            self.artist = artist
            self.bpm = bpm
            self.playing = playing
            self.bar = bar
            self.beatInBar = beatInBar
            self.part = part
            self.barsToNextPart = barsToNextPart
            self.nextPart = nextPart
        }
    }

    /// The status for one reading of rekordbox's master deck.
    ///
    /// The tempo is rounded to what the screen shows, so a tempo that wanders in the third decimal
    /// gives the same status again and redraws nothing.
    /// - Parameters:
    ///   - deck: the master deck; nil when there is none.
    ///   - map: the track's map; nil when its analysis was not found.
    ///   - output: what the follower made of this reading with that map.
    public static func reading(deck: RekordboxDeck?, map: RekordboxTrackMap?, output: RekordboxFollower.Output) -> RekordboxStatus {
        guard let deck, !deck.isEmpty, !(deck.title.isEmpty && deck.analysisPath.isEmpty) else { return .noTrack }
        guard let map else { return .noAnalysis(title: deck.title) }
        var next: TrackPart?
        if let bar = output.bar, let bars = output.barsToNextPart, map.bars.indices.contains(bar - 1 + bars) {
            next = map.bars[bar - 1 + bars].part
        }
        return .following(
            Info(
                title: deck.title, artist: deck.artist, bpm: ((output.bpm ?? 0) * 10).rounded() / 10, playing: output.playing,
                bar: output.bar, beatInBar: output.beatInBar, part: output.part, barsToNextPart: next == nil ? nil : output.barsToNextPart,
                nextPart: next))
    }
}

/// The rekordbox beat source in words, and what a part of a track means for Auto and for Energy.
public enum RekordboxWording {
    /// The versions of rekordbox Sidechain can read: "7.2.18".
    public static var supportedVersions: String {
        var versions: [String] = []
        for offsets in RekordboxOffsets.known where !versions.contains(offsets.version) { versions.append(offsets.version) }
        return versions.joined(separator: ", ")
    }

    /// "Breakdown", "Build", "Drop": the words Auto uses.
    public static func label(_ part: TrackPart) -> String { level(part).label }

    /// The level of Auto a part plays.
    public static func level(_ part: TrackPart) -> AutoLevel {
        switch part {
        case .breakdown: return .quiet
        case .build: return .medium
        case .drop: return .loud
        }
    }

    /// How far the part pushes Energy: 0 for a breakdown, 0.5 for a build, 1 for a drop.
    public static func drive(_ part: TrackPart?) -> Double {
        switch part {
        case .none, .breakdown: return 0
        case .build: return 0.5
        case .drop: return 1
        }
    }

    /// One short line for the Tempo pill: "rekordbox · 145.0 BPM", "rekordbox · paused",
    /// "rekordbox · not running", "rekordbox · re-sign needed", "rekordbox · 7.3.0 not supported",
    /// "rekordbox · no track", "rekordbox · no analysis".
    public static func short(_ status: RekordboxStatus) -> String {
        switch status {
        case .off: return String(localized: "rekordbox · off")
        case .notRunning: return String(localized: "rekordbox · not running")
        case .unknownVersion(let version):
            let name = shortVersion(version)
            if name.isEmpty { return String(localized: "rekordbox · version not supported") }
            return String(localized: "rekordbox · \(name) not supported")
        case .notReadable: return String(localized: "rekordbox · re-sign needed")
        case .noTrack: return String(localized: "rekordbox · no track")
        case .noAnalysis: return String(localized: "rekordbox · no analysis")
        case .following(let info):
            guard info.playing else { return String(localized: "rekordbox · paused") }
            return String(format: String(localized: "rekordbox · %.1f BPM"), info.bpm)
        }
    }

    /// One or two sentences for Setup, plain words, e.g.
    /// "Following STRANGERS by ALLEYCVT · bar 49, beat 1 · Drop · Breakdown in 16 bars".
    public static func detail(_ status: RekordboxStatus) -> String {
        switch status {
        case .off: return String(localized: "rekordbox is not followed.")
        case .notRunning: return String(localized: "rekordbox is not running. Open it on this Mac.")
        case .unknownVersion(let version):
            let name = shortVersion(version)
            let supported = supportedVersions
            if name.isEmpty {
                return String(localized: "This rekordbox is not supported yet. Sidechain reads rekordbox \(supported).")
            }
            return String(localized: "rekordbox \(name) is not supported yet. Sidechain reads rekordbox \(supported).")
        case .notReadable:
            return String(
                localized: "Sidechain cannot read rekordbox yet. Quit rekordbox, run Scripts/resign-rekordbox.sh once, then open it again.")
        case .noTrack: return String(localized: "No track on the master deck.")
        case .noAnalysis(let title):
            if title.isEmpty {
                return String(localized: "No analysis found for this track. Analyse it in rekordbox, then load it again.")
            }
            return String(localized: "No analysis found for \(title). Analyse the track in rekordbox, then load it again.")
        case .following(let info): return following(info)
        }
    }

    /// "Following STRANGERS by ALLEYCVT", then where the deck is, the part and what comes next.
    private static func following(_ info: RekordboxStatus.Info) -> String {
        let title = info.title.isEmpty ? String(localized: "a track without a title") : info.title
        let track = info.artist.isEmpty ? title : String(localized: "\(title) by \(info.artist)")
        var pieces = [info.playing ? String(localized: "Following \(track)") : String(localized: "Paused on \(track)")]
        if let bar = info.bar {
            let number = String(bar)
            if let beat = info.beatInBar {
                pieces.append(String(localized: "bar \(number), beat \(String(beat))"))
            } else {
                pieces.append(String(localized: "bar \(number)"))
            }
        }
        if let part = info.part { pieces.append(label(part)) }
        if let bars = info.barsToNextPart, let next = info.nextPart, bars > 0 {
            let name = label(next)
            pieces.append(bars == 1 ? String(localized: "\(name) in 1 bar") : String(localized: "\(name) in \(String(bars)) bars"))
        }
        return pieces.joined(separator: " · ")
    }

    /// "7.3.0" out of "7.3.0.0379": the version as rekordbox shows it, without the build number.
    static func shortVersion(_ version: String) -> String {
        version.split(separator: ".", omittingEmptySubsequences: false).prefix(3).joined(separator: ".")
    }
}
