import Foundation

/// From "where rekordbox's playhead is" to "what the lights should do": a beat for the timeline and
/// the part of the track that plays. Pure: no clock, no Link, no rekordbox. A value, not thread-safe.
///
/// Rules:
/// - The deck *plays* while its position keeps changing. A beat is only ever taken from a reading
///   whose position moved since the one before: a playhead that stands still (a pause, however
///   short) is never compared with the timeline, so the timeline runs on at the tempo it has and is
///   not dragged back. Once the playhead has stood still for `pausedAfter`, a Drop steps down to Breakdown.
/// - Readings may be coarse (rekordbox may move the position once per audio buffer), so the playhead
///   is carried forward at the deck's speed and only pulled towards each reading by `smoothing`.
///   A reading further than `jumpMs` from where the playhead was expected is a jump and is taken as it is.
/// - While it plays with a track map, the nearest beat of the grid is compared with the timeline the
///   way `AudioBeatFollower` compares a beat heard: in step within `tempoTolerance` and
///   `phaseTolerance`, pinned otherwise. A steady track therefore leaves the timeline alone.
/// - Beat 1 of the bar and the part come from the map, so nothing has to be heard or counted.
public struct RekordboxFollower: Sendable {
    /// The playhead must not have moved for this long before the deck counts as stopped.
    public static let pausedAfter = 1.0
    /// The playhead is carried forward between readings only while the position moved within this
    /// long (three polls at thirty a second): after that it is where the reading says.
    public static let carryFor = 0.1
    /// A reading this far (milliseconds of track) from where the playhead was expected is a jump:
    /// a seek, a cue, a loop or another track.
    public static let jumpMs = 60.0
    /// The share of the difference between a reading and the expected playhead that is taken up at
    /// each update (readings may be coarse: rekordbox may update the position once per audio buffer).
    public static let smoothing = 0.15
    /// The timeline's beat may fall this many seconds from rekordbox's before it is corrected.
    public static let phaseTolerance = 0.015
    /// The timeline's tempo may differ by this many BPM before it is corrected.
    public static let tempoTolerance = AudioBeatFollower.tempoTolerance
    /// How fast a deck may run against its grid (deck tempo / grid tempo); anything else is limited to it.
    static let speedRange: ClosedRange<Double> = 0.25...4

    public struct Output: Equatable, Sendable {
        /// What to tell the timeline: nothing, "still in step", or pin this beat.
        public var beat: AudioBeatFollower.Decision
        /// The playhead moved within the last `pausedAfter` seconds.
        public var playing: Bool
        /// The part to play; nil = leave the scene alone (no track map, or nothing played yet).
        public var part: TrackPart?
        /// The bar that plays, 1-based, and the beat in it, 1...4; nil without a map or before the first bar/beat.
        public var bar: Int?
        public var beatInBar: Int?
        /// Bars until the part changes (1 = the next bar); nil when it stays to the end or is unknown.
        public var barsToNextPart: Int?
        /// The deck's tempo now; nil for no deck or a tempo outside 20...400.
        public var bpm: Double?

        public init(
            beat: AudioBeatFollower.Decision, playing: Bool, part: TrackPart?, bar: Int?, beatInBar: Int?, barsToNextPart: Int?,
            bpm: Double?
        ) {
            self.beat = beat
            self.playing = playing
            self.part = part
            self.bar = bar
            self.beatInBar = beatInBar
            self.barsToNextPart = barsToNextPart
            self.bpm = bpm
        }
    }

    /// Where the playhead was after an update: `ms` of the track at `hostTime`.
    private struct Anchor: Sendable {
        var hostTime: TimeInterval
        var ms: Double
    }

    /// Where a playhead is in a map, for the display and for the part.
    private struct Place {
        var bar: Int?
        var beatInBar: Int?
        var barsToNextPart: Int?
        var part: TrackPart
    }

    /// The position of the reading before this one; nil before the first reading.
    private var previousSamples: Int64?
    /// Host time of the last reading whose position differed from the one before it.
    private var lastMove: TimeInterval?
    private var anchor: Anchor?
    /// The part of the last update that played with a map.
    private var lastPart: TrackPart?

    public init() {}

    /// Forget the playhead and the last part: call when another track or another deck is followed.
    public mutating func reset() {
        previousSamples = nil
        lastMove = nil
        anchor = nil
        lastPart = nil
    }

    /// - Parameters:
    ///   - deck: the deck to follow (the master); nil when there is none.
    ///   - map: the track's map with parts set; nil when it could not be found.
    ///   - hostTime: when `deck` was read, seconds on the Mac's host clock (`ProcessInfo.systemUptime`).
    ///   - offsetMs: "Light timing"; positive puts the lights later. Limited to `AudioBeatFollower.offsetRange`.
    ///   - link: reads the timeline at a host time; nil when there is none to read. Called at most once.
    public mutating func update(
        deck: RekordboxDeck?, map: RekordboxTrackMap?, at hostTime: TimeInterval, offsetMs: Double,
        link: (TimeInterval) -> AudioBeatFollower.LinkReading?
    ) -> Output {
        // 1. Nothing to follow.
        guard let deck, !deck.isEmpty, deck.bpm.isFinite, AudioBeatFollower.bpmRange.contains(deck.bpm) else {
            anchor = nil
            return Output(beat: .ignore, playing: false, part: steppedDownPart, bar: nil, beatInBar: nil, barsToNextPart: nil, bpm: nil)
        }

        // 2. Movement: the deck plays while its position keeps changing.
        let movedNow = previousSamples.map { $0 != deck.positionSamples } ?? false
        if movedNow { lastMove = hostTime }
        previousSamples = deck.positionSamples
        let sinceMove = lastMove.map { hostTime - $0 }
        let playing = sinceMove.map { $0 < Self.pausedAfter } ?? false
        let carried = sinceMove.map { $0 < Self.carryFor } ?? false

        // 3. How fast the track runs against its grid.
        let speed = Self.speed(deckBpm: deck.bpm, map: map, atMs: deck.positionMs)

        // 4. The playhead: carried forward from the last update and pulled towards the reading, or
        // the reading itself after a jump. Written so that a time that is not a number snaps too.
        var playhead = deck.positionMs
        if carried, let anchor {
            let expected = anchor.ms + (hostTime - anchor.hostTime) * 1000 * speed
            let difference = deck.positionMs - expected
            if abs(difference) <= Self.jumpMs { playhead = expected + Self.smoothing * difference }
        }
        anchor = Anchor(hostTime: hostTime, ms: playhead)

        // 5. Standing still: nothing for the timeline, and the display shows where the deck stands.
        guard playing else {
            let place = map.map { Self.place(in: $0, atMs: playhead, position: $0.beatPosition(atMs: playhead)) }
            return Output(
                beat: .ignore, playing: false, part: steppedDownPart, bar: place?.bar, beatInBar: place?.beatInBar,
                barsToNextPart: place?.barsToNextPart, bpm: deck.bpm)
        }

        // 6. Playing, but no grid to take a beat from.
        guard let map, let position = map.beatPosition(atMs: playhead), position.isFinite else {
            return Output(beat: .ignore, playing: true, part: nil, bar: nil, beatInBar: nil, barsToNextPart: nil, bpm: deck.bpm)
        }

        // 7. The nearest beat of the grid, at the host time it falls (or fell), against the timeline.
        let nearest = Int(min(max(position.rounded(), 0), Double(map.beats.count - 1)))
        let pinned = map.beats[nearest]
        let limited = min(max(offsetMs, AudioBeatFollower.offsetRange.lowerBound), AudioBeatFollower.offsetRange.upperBound)
        let offset = offsetMs.isFinite ? limited / 1000 : 0
        let time = hostTime + (pinned.timeMs - playhead) / 1000 / speed + offset
        // Only a reading that moved says where the playhead is now: one that stands still is either
        // a pause or a position rekordbox has not updated yet, and would pull the timeline back.
        let beat = movedNow ? Self.decide(bpm: deck.bpm, beatInBar: pinned.numberInBar, time: time, link: link) : .ignore

        let place = Self.place(in: map, atMs: playhead, position: position)
        lastPart = place.part
        return Output(
            beat: beat, playing: true, part: place.part, bar: place.bar, beatInBar: place.beatInBar,
            barsToNextPart: place.barsToNextPart, bpm: deck.bpm)
    }

    /// The last part that played, with a Drop stepped down to Breakdown; nil when nothing has played.
    private var steppedDownPart: TrackPart? { lastPart == .drop ? .breakdown : lastPart }

    /// Deck tempo / grid tempo at `ms`: the grid's tempo is that of the beat at or before `ms` (the
    /// first beat's before the grid, the last one's after it). 1 without a grid or when the ratio is
    /// not a number; limited to `speedRange`.
    static func speed(deckBpm: Double, map: RekordboxTrackMap?, atMs ms: Double) -> Double {
        guard let map, let position = map.beatPosition(atMs: ms), position.isFinite else { return 1 }
        let index = Int(min(max(position.rounded(.down), 0), Double(map.beats.count - 1)))
        let ratio = deckBpm / map.beats[index].bpm
        guard ratio.isFinite else { return 1 }
        return min(max(ratio, speedRange.lowerBound), speedRange.upperBound)
    }

    /// The bar, the beat in it and the part at `playhead`. `position` is `map.beatPosition(atMs: playhead)`.
    private static func place(in map: RekordboxTrackMap, atMs playhead: Double, position: Double?) -> Place {
        var beatInBar: Int?
        if let position, position.isFinite, position >= 0, let last = map.beats.indices.last {
            // After the last beat it stays the last beat, as the bar stays the last bar.
            beatInBar = map.beats[Int(min(position.rounded(.down), Double(last)))].numberInBar
        }
        guard let bar = map.barIndex(atMs: playhead) else {
            return Place(bar: nil, beatInBar: beatInBar, barsToNextPart: nil, part: .breakdown)
        }
        return Place(bar: bar + 1, beatInBar: beatInBar, barsToNextPart: map.barsUntilPartChanges(from: bar), part: map.bars[bar].part)
    }

    /// The comparison of `AudioBeatFollower.decide`, with this follower's phase tolerance: at `time`
    /// beat `beatInBar` of a bar falls and the tempo is `bpm`.
    private static func decide(
        bpm: Double, beatInBar: Int, time: TimeInterval, link: (TimeInterval) -> AudioBeatFollower.LinkReading?
    ) -> AudioBeatFollower.Decision {
        let follow = AudioBeatFollower.Follow(bpm: bpm, beatInBar: beatInBar, time: time)
        guard let reading = link(time), reading.bpm.isFinite, reading.beat.isFinite else { return .follow(follow) }
        // Beats from the nearest beat with this place in the bar to where the timeline is: −2..<2.
        var error = reading.beat - (Double(beatInBar) - 1)
        error -= 4 * (error / 4).rounded()
        let seconds = abs(error) * 60 / bpm
        let tempoAgrees = abs(reading.bpm - bpm) <= tempoTolerance
        return tempoAgrees && seconds <= phaseTolerance ? .inStep : .follow(follow)
    }
}
