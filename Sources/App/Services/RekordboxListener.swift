import Foundation
import SidechainEngine
import SidechainTempo

/// Follows rekordbox running on this Mac (only while the beat source is "rekordbox").
///
/// Thirty times a second it reads rekordbox's memory (`RekordboxMemoryReader`): which track is on
/// the master deck, its tempo and where the playhead is. The track's map (beat grid, bars and
/// their parts) is read once per track from rekordbox's analysis files. `RekordboxFollower` turns
/// the two into a beat for `timeline` (the Link session) and the part of the track that plays.
/// Nothing here sends light: it feeds the timeline, and through `onUpdate` Auto and the Energy boost.
///
/// Threads:
/// - Main actor: this class, the poll, the reader and every call to the timeline. One poll is a
///   few reads of memory (about 12 microseconds), with no file access and no logging.
/// - `RekordboxMapLoader`'s queue: reading analysis files and indexing the library. A map comes
///   back to the main actor and is kept only if the track is still the one it was read for.
@MainActor
final class RekordboxListener: ObservableObject {
    /// What is followed, or why nothing is. Assigned only when it changes: the bar and the beat in
    /// it change a few times a second, the rest a few times per track.
    @Published private(set) var status: RekordboxStatus = .off
    /// The part of the track that plays, with a Drop stepped down to Breakdown once the deck has
    /// stood still for a second; nil when it is not known (no track map, or nothing played yet).
    private(set) var part: TrackPart?
    /// rekordbox is open, the master deck's track has a map and the deck plays.
    private(set) var isFollowing = false
    /// rekordbox is open and the master deck's track has a map, playing or not: Auto takes `part`.
    private(set) var hasTrack = false
    /// The master deck's tempo, to a tenth of a BPM; nil without a deck.
    private(set) var bpm: Double?
    /// "Light timing" in milliseconds; positive puts the lights later.
    var offsetMs = 0.0
    /// How much bass and how much of the mids a bar needs to count towards a Drop. A change names
    /// the bars of the track that is loaded again, at once.
    var dropSettings = RekordboxSections.Settings.standard {
        didSet { if dropSettings != oldValue { nameBars() } }
    }
    /// The bars of the master deck's track with their bass, their mids and their part, for the strip
    /// in Setup; empty without a track map. Assigned when the track or `dropSettings` changes.
    @Published private(set) var bars: [RekordboxBar] = []
    /// The waveform of the master deck's track, for the Track card; nil without a track map and for
    /// a track without one. Assigned when the track changes.
    @Published private(set) var waveform: RekordboxWaveform?
    /// Where the master deck's playhead is, in milliseconds of the track; nil without a track on it.
    /// Not published: it changes with every poll. The Track card's playhead reads it on its own clock.
    private(set) var positionMs: Double?
    /// Called on the main actor after every poll that read rekordbox, whenever `status` changed
    /// without one, and once when following stops.
    var onUpdate: (() -> Void)?

    static let pollsPerSecond = 30.0
    /// While rekordbox cannot be opened, it is looked for this often.
    static let attachEvery: TimeInterval = 2
    /// A track whose analysis was not found is looked up again this often (it may just have been
    /// imported, or its analysis may just have finished).
    static let lookUpAgainEvery: TimeInterval = 10

    /// What makes a track "the same track": a change of any of these starts afresh.
    private struct Track: Equatable {
        var deck: Int
        var analysisPath: String
        var title: String
        var artist: String
    }

    private enum MapState {
        /// No track, or one that cannot be looked up.
        case none
        /// Asked for, not back yet.
        case loading
        case loaded
        /// Its analysis was not found.
        case missing
    }

    private let reader = RekordboxMemoryReader()
    private let loader = RekordboxMapLoader()
    private var timeline: AudioBeatTimeline?
    private var timer: Timer?
    private var attached = false
    private var lastAttach: TimeInterval = -.infinity
    private var follower = RekordboxFollower()
    private var track: Track?
    private var map: RekordboxTrackMap?
    private var mapState = MapState.none
    private var mapAsked: TimeInterval = -.infinity
    /// Counts the tracks followed: a map that comes back for an earlier one is dropped.
    private var generation = 0

    /// Where the beats go (the Link session).
    func setTimeline(_ timeline: AudioBeatTimeline?) { self.timeline = timeline }

    /// Starts following. Idempotent.
    func start() {
        guard timer == nil else { return }
        lastAttach = -.infinity
        // Choosing the source again is the user's way to say "try once more".
        reader.askAgain()
        let timer = Timer(timeInterval: 1 / Self.pollsPerSecond, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = 0.004
        // Common modes: the beat is followed while a slider is dragged or a menu is open.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        tick()
    }

    /// Stops following and lets go of rekordbox. Idempotent; after it no beat reaches the timeline.
    func stop() {
        guard let timer else { return }
        timer.invalidate()
        self.timer = nil
        reader.detach()
        attached = false
        forgetTrack()
        publish(.off)
        onUpdate?()
    }

    // MARK: The poll

    private func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        if !attached {
            guard now - lastAttach >= Self.attachEvery else { return }
            lastAttach = now
            if let failure = reader.attach() {
                if publish(Self.status(for: failure)) { onUpdate?() }
                return
            }
            attached = true
        }
        guard let reading = reader.read() else {
            // rekordbox went away: let go, and look for it again later.
            reader.detach()
            attached = false
            lastAttach = now
            forgetTrack()
            publish(.notRunning)
            onUpdate?()
            return
        }
        follow(reading, at: ProcessInfo.processInfo.systemUptime)
        onUpdate?()
    }

    /// One reading of rekordbox, taken at `time` on the host clock.
    private func follow(_ reading: RekordboxReading, at time: TimeInterval) {
        let master = reading.master
        let deck = master.flatMap { $0.isEmpty ? nil : $0 }
        let playing = deck.map {
            Track(deck: reading.masterDeck, analysisPath: $0.analysisPath, title: $0.title, artist: $0.artist)
        }
        if playing != track {
            changeTrack(to: playing, at: time)
        } else if mapState == .missing, time - mapAsked >= Self.lookUpAgainEvery, let track {
            loadMap(for: track, at: time)
        }

        let output = follower.update(deck: master, map: map, at: time, offsetMs: offsetMs) { timeline?.reading(atHostTime: $0) }
        switch output.beat {
        case .ignore: break
        case .inStep: timeline?.confirmExternalBeat()
        case .follow(let beat): timeline?.followBeat(bpm: beat.bpm, beatInBar: beat.beatInBar, atHostTime: beat.time)
        }

        // The plain values first: whoever observes `status` reads them with it.
        positionMs = deck?.positionMs
        part = output.part
        hasTrack = map != nil
        isFollowing = map != nil && output.playing
        bpm = output.bpm.map { ($0 * 10).rounded() / 10 }
        if mapState == .loading {
            // A map is on its way (milliseconds, or a moment longer when the library is indexed):
            // what was shown about rekordbox stays, so "no analysis" does not flash at every track.
            switch status {
            case .following, .noAnalysis, .noTrack: break
            case .off, .notRunning, .unknownVersion, .notReadable: publish(.noTrack)
            }
        } else {
            publish(RekordboxStatus.reading(deck: deck, map: map, output: output))
        }
    }

    // MARK: The track's map

    /// Another track, another deck or no track: the follower starts afresh and the map is asked for.
    private func changeTrack(to next: Track?, at time: TimeInterval) {
        generation += 1
        follower.reset()
        track = next
        map = nil
        mapState = .none
        if !bars.isEmpty { bars = [] }
        if waveform != nil { waveform = nil }
        guard let next, !(next.analysisPath.isEmpty && next.title.isEmpty) else { return }
        mapState = .loading
        loadMap(for: next, at: time)
    }

    /// Reads the track's map off the main thread; it is kept only if the track is still this one.
    private func loadMap(for track: Track, at time: TimeInterval) {
        generation += 1
        let asked = generation
        mapAsked = time
        loader.load(analysisPath: track.analysisPath, title: track.title, artist: track.artist) { [weak self] loaded in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.keep(loaded, asked: asked) }
            }
        }
    }

    private func keep(_ loaded: RekordboxTrackMap?, asked: Int) {
        guard asked == generation, timer != nil, track != nil else { return }
        map = loaded
        mapState = loaded == nil ? .missing : .loaded
        nameBars()
    }

    /// Names every bar of the loaded map Breakdown, Build or Drop with `dropSettings` (a hundred
    /// or two bars: microseconds) and shows them, with the map's waveform.
    private func nameBars() {
        guard var named = map else {
            if !bars.isEmpty { bars = [] }
            if waveform != nil { waveform = nil }
            return
        }
        RekordboxSections.apply(to: &named, settings: dropSettings)
        map = named
        if bars != named.bars { bars = named.bars }
        // After a move of the lines in Setup it is the same waveform in the same storage, which
        // compares equal without a look at its columns.
        if waveform != named.waveform { waveform = named.waveform }
    }

    private func forgetTrack() {
        generation += 1
        follower.reset()
        track = nil
        map = nil
        mapState = .none
        if !bars.isEmpty { bars = [] }
        if waveform != nil { waveform = nil }
        positionMs = nil
        part = nil
        isFollowing = false
        hasTrack = false
        bpm = nil
    }

    // MARK: Status

    /// Assigns `status` only when it differs, so SwiftUI is not told thirty times a second.
    @discardableResult
    private func publish(_ next: RekordboxStatus) -> Bool {
        guard next != status else { return false }
        status = next
        return true
    }

    private static func status(for failure: RekordboxMemoryReader.Failure) -> RekordboxStatus {
        switch failure {
        case .notRunning: return .notRunning
        case .unknownVersion(let version): return .unknownVersion(version)
        case .notReadable: return .notReadable
        }
    }
}

/// Reads track maps out of rekordbox's analysis files, off the main thread.
///
/// `@unchecked Sendable`: `index` and `indexedAt` are only read and written on `queue`, which is
/// serial. `load` may be called from any thread; it only puts work on the queue.
private final class RekordboxMapLoader: @unchecked Sendable {
    /// The library is indexed again at most this often.
    static let indexAgainAfter: TimeInterval = 10

    private let queue = DispatchQueue(label: "sidechain.rekordbox.maps", qos: .utility)
    /// Every analysed track of the library by the key of its file name; nil until it is first needed.
    private var index: [(key: String, folder: URL)]?
    private var indexedAt: TimeInterval = -.infinity

    /// The map of a track (its bars not yet named): from the folder its analysis path lies in, or,
    /// without a path (a track loaded before its analysis finished) or without a readable file
    /// there, from the folder found by title and artist.
    /// - Parameter completion: called on the loader's queue with the map, or nil when there is none.
    func load(analysisPath: String, title: String, artist: String, completion: @escaping @Sendable (RekordboxTrackMap?) -> Void) {
        queue.async { [self] in
            var map = RekordboxLibrary.folder(ofAnalysisPath: analysisPath).flatMap(Self.map(in:))
            if map == nil { map = byTitle(title, artist: artist) }
            completion(map)
        }
    }

    /// On `queue`. A title that the index does not have is looked for once more in a fresh index,
    /// unless the index is younger than `indexAgainAfter` (the track may just have been imported).
    private func byTitle(_ title: String, artist: String) -> RekordboxTrackMap? {
        guard !RekordboxLibrary.key(title).isEmpty else { return nil }
        if let index, let folder = RekordboxLibrary.folder(title: title, artist: artist, in: index), let map = Self.map(in: folder) {
            return map
        }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - indexedAt >= Self.indexAgainAfter else { return nil }
        let fresh = RekordboxLibrary.index(root: RekordboxLibrary.defaultRoot())
        index = fresh
        indexedAt = now
        return RekordboxLibrary.folder(title: title, artist: artist, in: fresh).flatMap(Self.map(in:))
    }

    /// A folder's map. The listener names its bars, with the user's settings.
    private static func map(in folder: URL) -> RekordboxTrackMap? { RekordboxLibrary.load(folder: folder) }
}
