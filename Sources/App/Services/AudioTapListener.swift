import CoreAudio
import Darwin
import Foundation
import SidechainEngine
import SidechainTempo

/// Hears the music this Mac plays to one audio output (only when the beat source is "Listen").
///
/// No microphone: a Core Audio process tap (macOS 14.2+) copies what every app sends to the
/// chosen output device. The tap is scoped to that device and is not mixed down, so its channels
/// stay apart: on a DJ controller with master on 1–2 and headphone cue on 3–4, only the chosen
/// pair is heard.
///
/// Threads:
/// - Main actor: this class, every published value, start and stop.
/// - Audio IO thread (realtime): averages the chosen pair into a ring buffer, nothing else.
/// - Analysis queue (serial): empties the ring every 10 ms, runs the beat analysis
///   (`AudioBeatPipeline`), which tells the timeline about beats, and calls `onSamples` and
///   `onSilence`.
///
/// The beats go straight from the analysis queue to `timeline` (the Link session) with their
/// own time stamps, and the start and the end of a silence go straight to `onSilence`, so neither
/// waits for the main thread. The screen gets the level, the tempo and the lock about ten times a
/// second.
@MainActor
final class AudioTapListener: ObservableObject {
    typealias OutputDevice = (uid: String, name: String, channels: Int)

    /// What is being heard.
    struct Source: Equatable {
        var deviceUID: String
        var deviceName: String
        /// Channel pairs the device offers.
        var pairs: Int
        /// The pair in use: 0 = channels 1–2.
        var pair: Int
        var sampleRate: Double
    }

    /// True while the tap is open and its IO is started.
    @Published private(set) var isRunning = false
    /// False when the tap is open but has delivered no audio buffers for more than a second.
    @Published private(set) var isReceiving = false
    /// Peak of the chosen pair over the last tenth of a second, 0…1 on a decibel scale
    /// (0 = −60 dBFS or less, 1 = full scale). Updated about thirty times a second.
    @Published private(set) var level: Double = 0
    /// Why nothing is heard, or what was changed to keep listening (a missing device or channel
    /// pair falls back to one that exists). Can be set while `isRunning` is true.
    @Published private(set) var error: String?
    @Published private(set) var source: Source?
    /// Audio outputs to choose from, refreshed when devices come and go while listening.
    @Published private(set) var devices: [OutputDevice] = []
    /// Tempo heard in the music, to a tenth of a BPM; nil until one is found. It stays through a
    /// breakdown (the last tempo) and is forgotten when listening restarts.
    @Published private(set) var bpm: Double?
    /// True while the beats heard are steady: only then are they sent to `timeline`.
    @Published private(set) var locked = false
    /// 0…1 in steps of 0.01: the bass against the loudest bass heard recently. A drop reads near 1,
    /// a breakdown near 0. Updated about thirty times a second.
    @Published private(set) var energy: Double = 0
    /// The true loudness, the bass and whether anything plays (see `SoundReading`). Published only
    /// when the meter moves by a hundredth, the silence begins or ends, or the bass comes or goes
    /// (`HeardSound`), so a steady track redraws nothing. `SoundReading.none` while not listening.
    @Published private(set) var sound = SoundReading.none
    /// The bass carries the music in `sound`: a kick or a bass line. Changes only together with `sound`.
    private(set) var bassPresent = false
    private var heard = HeardSound()

    /// Sound is arriving on the chosen channels (not silence, not a tap without buffers).
    var hearsSound: Bool { isRunning && isReceiving && level > 0 }

    /// Music plays: sound arrives and it is not a silence between or inside tracks. The only time
    /// Auto judges the music, the music pushes Energy and the meter has something to show. A locked
    /// beat is not needed: the loudness is there before the tempo is, and through every part without
    /// a beat.
    var hearsMusic: Bool { hearsSound && !sound.silent }

    /// Called on the main actor after `bpm`, `locked`, `energy`, `sound` and `level` were refreshed: about
    /// thirty times a second while listening, and once when listening stops.
    var onUpdate: (() -> Void)?

    /// Where the beats go (the Link session). Called on the analysis queue.
    var timeline: AudioBeatTimeline? {
        didSet { pipeline.setTimeline(timeline) }
    }

    /// "Light timing" in milliseconds; positive puts the lights later.
    var offsetMs: Double = 0 {
        didSet { pipeline.setOffset(offsetMs) }
    }

    /// Called on the analysis queue (never the main thread, never the audio IO thread) with
    /// `(samples, hostTime, sampleRate)`:
    /// - `samples`: mono, the average of the chosen channel pair, −1…1, in playing order.
    /// - `hostTime`: time of `samples[0]` in seconds on the Mac's host clock, the clock of
    ///   `ProcessInfo.processInfo.systemUptime` and of `mach_absolute_time()` converted to seconds.
    ///   It is the time the audio was handed to the output, a few milliseconds in the past.
    /// - `sampleRate`: frames per second; constant between a start and the next restart.
    /// Blocks arrive in order; after a stall the oldest audio is skipped, so `hostTime` can jump.
    var onSamples: (@Sendable ([Float], TimeInterval, Double) -> Void)? {
        didSet { sink.set(onSamples) }
    }

    /// Called on the analysis queue (never the main thread, never the audio IO thread) the moment the
    /// music stops (`true`) or comes back (`false`): within 10 ms of the listener knowing, not with
    /// the next report to the screen. Only changes are told, starting from "not silent", and a
    /// listener that closes in a silence ends it with `false`, so whoever holds the lights still
    /// never keeps them so after listening stopped. A listener that gets no audio at all counts as
    /// silence. Set it before `start`: a session takes the handler when it opens.
    var onSilence: (@Sendable (Bool) -> Void)?

    /// Process taps exist from macOS 14.2.
    static var isSupported: Bool {
        if #available(macOS 14.2, *) { return true }
        return false
    }

    private let sink = AudioSampleSink()
    private let pipeline = AudioBeatPipeline()
    private var session: AudioTapSession?
    private var wanted = false
    private var wantedUID: String?
    private var wantedChannel = 0
    /// The last target a session was opened for, also when opening failed: device notifications
    /// retry only when the target changes.
    private var attempted: AudioTapTarget?
    private var generation = 0
    /// The client pointer of the Core Audio property listeners; see `AudioHardwareObserver`.
    private var observer: UnsafeMutableRawPointer?
    private var systemListeners: [AudioHAL.Listened] = []
    private var deviceListeners: [AudioHAL.Listened] = []

    /// Starts listening, or restarts with a new device or channel pair.
    /// - Parameters:
    ///   - deviceUID: Core Audio UID of the output; nil follows the system output.
    ///   - channel: channel pair, 0 = channels 1–2, 1 = channels 3–4.
    func start(deviceUID: String?, channel: Int) {
        wanted = true
        wantedUID = deviceUID
        wantedChannel = channel
        installSystemListeners()
        reconcile(explicit: true)
    }

    /// Stops listening and removes the tap and its private device.
    func stop() {
        wanted = false
        attempted = nil
        closeSession()
        remove(&deviceListeners)
        remove(&systemListeners)
        error = nil
    }

    func refreshDevices() {
        let found = Self.outputDevices()
        let same = found.count == devices.count && zip(found, devices).allSatisfy { $0 == $1 }
        if !same { devices = found }
    }

    /// Audio outputs of this Mac, in the system's order.
    nonisolated static func outputDevices() -> [OutputDevice] {
        AudioHAL.outputDevices().map { (uid: $0.uid, name: $0.name, channels: $0.streams.reduce(0, +)) }
    }

    /// "1–2" for pair 0, "3–4" for pair 1.
    nonisolated static func channelLabel(pair: Int) -> String { "\(pair * 2 + 1)–\(pair * 2 + 2)" }

    // MARK: Opening and closing

    /// Opens a session for what is wanted now. Device notifications call this with
    /// `explicit == false`: nothing happens then unless the target changed, so a target that
    /// failed is not retried in a loop by the notifications its own attempt causes.
    private func reconcile(explicit: Bool) {
        guard wanted else { return }
        refreshDevices()
        guard Self.isSupported else {
            closeSession()
            error = String(localized: "Listen needs macOS 14.2 or later.")
            return
        }
        let resolved = AudioTapTarget.resolve(deviceUID: wantedUID, channel: wantedChannel)
        guard let target = resolved.target else {
            attempted = nil
            closeSession()
            remove(&deviceListeners)
            error = resolved.note ?? String(localized: "No audio output found.")
            return
        }
        if !explicit, target == attempted { return }
        attempted = target
        closeSession()
        watch(device: target.deviceID)

        generation += 1
        let current = generation
        let opened = AudioTapSession(target: target, sink: sink, pipeline: pipeline, onSilence: onSilence ?? { _ in }) {
            [weak self] status in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.receive(status, generation: current) }
            }
        }
        do {
            try opened.open()
        } catch {
            opened.close()
            self.error = (error as? AudioTapFailure)?.message ?? error.localizedDescription
            return
        }
        session = opened
        isRunning = true
        isReceiving = true
        source = Source(
            deviceUID: target.uid, deviceName: target.name, pairs: AudioChannelPair.count(streams: target.streams),
            pair: target.place.pair, sampleRate: opened.sampleRate)
        error = resolved.note
    }

    private func closeSession() {
        let wasOpen = session != nil
        // `close()` waits for the analysis queue, so no beat is sent after this line.
        session?.close()
        session = nil
        generation += 1
        // The next audio is other audio: the tempo and the bar count start again.
        pipeline.restart()
        if isRunning { isRunning = false }
        if isReceiving { isReceiving = false }
        if level != 0 { level = 0 }
        if source != nil { source = nil }
        if bpm != nil { bpm = nil }
        if locked { locked = false }
        if energy != 0 { energy = 0 }
        heard = HeardSound()
        bassPresent = false
        if sound != .none { sound = .none }
        if wasOpen { onUpdate?() }
    }

    private func receive(_ status: AudioTapSession.Status, generation: Int) {
        guard generation == self.generation, session != nil else { return }
        if level != status.level { level = status.level }
        if isReceiving != status.receiving { isReceiving = status.receiving }
        // Rounded to what the screen shows, so a tempo that wanders in the third decimal and a
        // steady bass do not redraw anything.
        let tempo = status.bpm.map { ($0 * 10).rounded() / 10 }
        let bass = (status.energy * 100).rounded() / 100
        if bpm != tempo { bpm = tempo }
        if locked != status.locked { locked = status.locked }
        if energy != bass { energy = bass }
        if heard.take(SoundReading(loudness: status.loudness, bass: status.bass, silent: status.silent)) {
            // The flag first: whoever observes `sound` reads the two together.
            bassPresent = heard.bassPresent
            sound = heard.sound
        }
        onUpdate?()
    }

    // MARK: Device changes

    private func hardwareChanged() { reconcile(explicit: false) }

    /// Core Audio calls the observer on a thread of its own; it only hops to the main queue.
    private func observerPointer() -> UnsafeMutableRawPointer {
        if let observer { return observer }
        let box = AudioHardwareObserver { [weak self] in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.hardwareChanged() }
            }
        }
        // Never released: Core Audio may still be inside a call to it while a listener is being
        // removed. It is one small object for the life of the app and holds this class weakly.
        let pointer = Unmanaged.passRetained(box).toOpaque()
        observer = pointer
        return pointer
    }

    /// Devices added or removed, and a new system output.
    private func installSystemListeners() {
        guard systemListeners.isEmpty else { return }
        let client = observerPointer()
        for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice] {
            if let l = AudioHAL.listen(AudioHAL.system, selector, kAudioObjectPropertyScopeGlobal, client) { systemListeners.append(l) }
        }
    }

    /// A new sample rate or channel layout on the device being heard.
    private func watch(device: AudioDeviceID) {
        remove(&deviceListeners)
        let client = observerPointer()
        if let l = AudioHAL.listen(device, kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal, client) {
            deviceListeners.append(l)
        }
        if let l = AudioHAL.listen(device, kAudioDevicePropertyStreamConfiguration, kAudioObjectPropertyScopeOutput, client) {
            deviceListeners.append(l)
        }
    }

    private func remove(_ listeners: inout [AudioHAL.Listened]) {
        if let observer {
            for l in listeners { AudioHAL.unlisten(l, observer) }
        }
        listeners.removeAll()
    }
}

/// What Core Audio's property listeners call. `notify` runs on a Core Audio thread.
private final class AudioHardwareObserver: Sendable {
    let notify: @Sendable () -> Void
    init(notify: @escaping @Sendable () -> Void) { self.notify = notify }
}

// MARK: - Target

/// The device, stream and channels one session listens to.
private struct AudioTapTarget: Equatable {
    var deviceID: AudioDeviceID
    var uid: String
    var name: String
    /// The device's nominal sample rate, so a change restarts the session.
    var sampleRate: Double
    /// Channels of each output stream of the device.
    var streams: [Int]
    var place: AudioChannelPair

    /// Picks the device for `deviceUID` (nil or not connected: the system output) and the place
    /// of the channel pair on it. `note` says what was changed, or why there is no target.
    static func resolve(deviceUID: String?, channel: Int) -> (target: AudioTapTarget?, note: String?) {
        let devices = AudioHAL.outputDevices()
        var note: String?
        var chosen = deviceUID.flatMap { uid in devices.first { $0.uid == uid } }
        if chosen == nil {
            let fallbackID = AudioHAL.defaultOutputDevice()
            chosen = devices.first { $0.id == fallbackID } ?? devices.first
            if deviceUID != nil, let chosen {
                note = String(
                    localized: "The chosen audio output is not connected. Listening to \(String(describing: chosen.name)) instead.")
            }
        }
        guard let device = chosen, let place = AudioChannelPair.locate(pair: channel, streams: device.streams) else {
            return (nil, String(localized: "No audio output found."))
        }
        if place.pair != channel {
            let asked = AudioTapListener.channelLabel(pair: max(0, channel))
            let used = AudioTapListener.channelLabel(pair: place.pair)
            let text = String(
                localized:
                    "\(String(describing: device.name)) has no channels \(String(describing: asked)). Listening to channels \(String(describing: used))."
            )
            note = note.map { $0 + " " + text } ?? text
        }
        let target = AudioTapTarget(
            deviceID: device.id, uid: device.uid, name: device.name, sampleRate: device.sampleRate, streams: device.streams, place: place)
        return (target, note)
    }
}

private struct AudioTapFailure: Error {
    var message: String

    /// "Could not start the audio tap ('nope', -1)."-style text: the four-character code Core
    /// Audio uses when the status has one, and the number.
    static func status(_ status: OSStatus, _ what: String) -> AudioTapFailure {
        let n = UInt32(bitPattern: status)
        let bytes = [UInt8(n >> 24), UInt8((n >> 16) & 0xFF), UInt8((n >> 8) & 0xFF), UInt8(n & 0xFF)]
        let printable = bytes.allSatisfy { $0 >= 0x20 && $0 < 0x7F }
        let code = printable ? "'\(String(decoding: bytes, as: UTF8.self))', \(status)" : "\(status)"
        return AudioTapFailure(message: String(localized: "\(String(describing: what)) (Core Audio error \(String(describing: code)))."))
    }
}

// MARK: - Session

/// Hands samples to the current `onSamples` handler from the analysis queue.
/// `@unchecked Sendable`: `handler` is only read or written while holding `lock`.
private final class AudioSampleSink: @unchecked Sendable {
    typealias Handler = @Sendable ([Float], TimeInterval, Double) -> Void
    private let lock = NSLock()
    private var handler: Handler?

    func set(_ new: Handler?) {
        lock.lock()
        handler = new
        lock.unlock()
    }

    func deliver(_ samples: [Float], _ time: TimeInterval, _ sampleRate: Double) {
        lock.lock()
        let current = handler
        lock.unlock()
        current?(samples, time, sampleRate)
    }
}

/// One tap, its private aggregate device, the IOProc and the analysis timer.
///
/// `@unchecked Sendable`: `open` and `close` are called on the main thread and own the Core Audio
/// identifiers. `ring` and `sampleRate` are set in `open` before the timer and the IOProc start
/// and never change afterwards. `peak`, `lastAudio`, `statusPacer`, `started`, `heard` and `silence`
/// belong to `queue`.
private final class AudioTapSession: @unchecked Sendable {
    struct Status: Sendable {
        var level: Double
        var receiving: Bool
        /// Tempo heard; nil until one is found.
        var bpm: Double?
        /// The beats are steady and are being sent to the timeline.
        var locked: Bool
        /// 0…1 bass against its recent peak.
        var energy: Double
        /// True loudness in dBFS: RMS, the higher of the last 0.4 s and the last second of sound.
        var loudness: Double
        /// True level below 150 Hz in dBFS, as it goes with the loudness.
        var bass: Double
        /// Nothing is playing, or no audio buffers arrive at all.
        var silent: Bool
    }

    let target: AudioTapTarget
    private(set) var sampleRate: Double = 0

    private let sink: AudioSampleSink
    private let pipeline: AudioBeatPipeline
    private let onStatus: @Sendable (Status) -> Void
    /// Told on `queue` when a silence begins or ends; see `AudioTapListener.onSilence`.
    private let onSilence: @Sendable (Bool) -> Void
    private let queue = DispatchQueue(label: "sidechain.audio-tap.analysis", qos: .userInitiated)
    private var ring: AudioSampleRing?
    private var timer: DispatchSourceTimer?
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private var ioStarted = false

    /// The largest sample of the last ten runs of `drain`: a tenth of a second, however often it is reported.
    private var peak = PeakWindow(ticks: 10)
    private var started: TimeInterval = 0
    private var lastAudio: TimeInterval?
    /// Which runs of `drain` (one every 10 ms) carry a report: thirty a second, the rate the lights
    /// themselves are drawn at. The analysis runs on every 10 ms of audio whatever this is.
    private var statusPacer = ReportPacer(interval: 1.0 / 30)
    /// What the beat analysis said after the latest block of audio.
    private var heard = AudioAnalysisStatus(bpm: nil, locked: false, level: 0, energy: 0)
    /// The silence last told to `onSilence`, so it hears about changes only.
    private var silence = SilenceEdges()

    init(
        target: AudioTapTarget, sink: AudioSampleSink, pipeline: AudioBeatPipeline,
        onSilence: @escaping @Sendable (Bool) -> Void, onStatus: @escaping @Sendable (Status) -> Void
    ) {
        self.target = target
        self.sink = sink
        self.pipeline = pipeline
        self.onSilence = onSilence
        self.onStatus = onStatus
    }

    /// Without `close()`, the tap and the private device would stay until the app quits.
    deinit { releaseHardware() }

    /// Creates the tap, a private aggregate device that carries it, and an IOProc on that device.
    /// On an error the caller calls `close()`, which removes whatever was created.
    func open() throws {
        guard #available(macOS 14.2, *) else {
            throw AudioTapFailure(message: String(localized: "Listen needs macOS 14.2 or later."))
        }
        // Everything every process plays to this stream of this device, channels kept apart.
        let description = CATapDescription(excludingProcesses: [], deviceUID: target.uid, stream: UInt(target.place.stream))
        description.name = "Sidechain Listen"
        description.isPrivate = true
        description.isMixdown = false
        description.muteBehavior = .unmuted
        var tap = AudioObjectID(kAudioObjectUnknown)
        let tapStatus = AudioHardwareCreateProcessTap(description, &tap)
        guard tapStatus == noErr, tap != kAudioObjectUnknown else {
            throw AudioTapFailure.status(tapStatus, String(localized: "Could not create the audio tap"))
        }
        tapID = tap

        guard let tapUID = AudioHAL.string(tap, kAudioTapPropertyUID) else {
            throw AudioTapFailure(message: String(localized: "The audio tap has no identifier."))
        }
        // The format of the tap is the format its audio has in the aggregate device.
        let format = AudioHAL.value(tap, kAudioTapPropertyFormat, initial: AudioStreamBasicDescription())
        if let format, format.mFormatID != 0 {
            let isFloat = format.mFormatID == kAudioFormatLinearPCM && format.mFormatFlags & kAudioFormatFlagIsFloat != 0
            guard isFloat, format.mBitsPerChannel == 32 else {
                throw AudioTapFailure(message: String(localized: "The audio tap uses a sample format Sidechain cannot read."))
            }
            let needed = (target.place.right ?? target.place.left) + 1
            let offered = Int(format.mChannelsPerFrame)
            guard offered >= needed else {
                let wanted = AudioTapListener.channelLabel(pair: target.place.pair)
                throw AudioTapFailure(
                    message: String(
                        localized:
                            "The audio tap offers \(String(describing: offered)) channels, so channels \(String(describing: wanted)) of \(String(describing: target.name)) cannot be heard."
                    ))
            }
        }
        let tapRate = format?.mSampleRate ?? 0
        let rate = tapRate > 0 ? tapRate : target.sampleRate
        guard rate > 0 else {
            throw AudioTapFailure(message: String(localized: "The audio output reports no sample rate."))
        }
        sampleRate = rate
        // One second of audio: the analysis queue reads every 10 ms, so this only fills in a stall.
        let ring = AudioSampleRing(capacity: Int(rate.rounded()), sampleRate: rate)
        self.ring = ring

        // A private aggregate device with the tap as its only input. Private devices are visible
        // to this process alone and are removed by the system when the process ends.
        let tapEntry: [String: Any] = [kAudioSubTapUIDKey: tapUID]
        let composition: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Sidechain Listen",
            kAudioAggregateDeviceUIDKey: "io.github.ry4nwong.sidechain.listen." + UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapListKey: [tapEntry],
        ]
        var aggregate = AudioObjectID(kAudioObjectUnknown)
        let aggregateStatus = AudioHardwareCreateAggregateDevice(composition as CFDictionary, &aggregate)
        guard aggregateStatus == noErr, aggregate != kAudioObjectUnknown else {
            throw AudioTapFailure.status(aggregateStatus, String(localized: "Could not create the listening device"))
        }
        aggregateID = aggregate

        let block = Self.ioBlock(ring: ring, left: target.place.left, right: target.place.right)
        var proc: AudioDeviceIOProcID?
        // No dispatch queue: the block runs on the audio IO thread itself.
        let procStatus = AudioDeviceCreateIOProcIDWithBlock(&proc, aggregate, nil, block)
        guard procStatus == noErr, let proc else {
            throw AudioTapFailure.status(procStatus, String(localized: "Could not read from the audio tap"))
        }
        procID = proc

        let startStatus = AudioDeviceStart(aggregate, proc)
        guard startStatus == noErr else {
            throw AudioTapFailure.status(startStatus, String(localized: "Could not start the audio tap"))
        }
        ioStarted = true
        startTimer()
    }

    /// Stops and removes everything, in the reverse order of `open()`, then waits for the
    /// analysis queue: no `onSamples` call is made after this returns, and a silence that was told
    /// to `onSilence` has been ended there. Main thread; must not be called from an `onSamples` or
    /// `onSilence` handler.
    func close() {
        releaseHardware()
        // After the last drain, on its queue: the end of the silence is the last thing told.
        queue.sync {
            if let ended = silence.close() { onSilence(ended) }
        }
    }

    /// IOProc stopped, IOProc destroyed, aggregate device destroyed, tap destroyed.
    private func releaseHardware() {
        if let procID {
            if ioStarted { AudioDeviceStop(aggregateID, procID) }
            AudioDeviceDestroyIOProcID(aggregateID, procID)
        }
        procID = nil
        ioStarted = false
        if aggregateID != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(aggregateID) }
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        if tapID != kAudioObjectUnknown, #available(macOS 14.2, *) { AudioHardwareDestroyProcessTap(tapID) }
        tapID = AudioObjectID(kAudioObjectUnknown)
        timer?.cancel()
        timer = nil
    }

    // MARK: Audio IO thread

    /// The realtime part. It finds the two channels in the buffer list (one buffer with all the
    /// channels interleaved, or one buffer per channel), and the ring averages them into mono.
    /// No allocation, no Swift concurrency; the only lock is the ring's, held for one block.
    ///
    /// Host time: `AudioTimeStamp.mHostTime` counts `mach_absolute_time()` ticks. Ticks times
    /// `numer / denom` of `mach_timebase_info` are nanoseconds (1/1 on Intel, 125/3 on Apple
    /// silicon), so `ticks * numer / denom / 1e9` is seconds on the clock of
    /// `ProcessInfo.processInfo.systemUptime`. The input time stamp is the time of the first frame
    /// of the block.
    private static func ioBlock(ring: AudioSampleRing, left: Int, right: Int?) -> AudioDeviceIOBlock {
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        let nanosPerTick = Double(timebase.numer) / Double(max(1, timebase.denom))
        let secondsPerTick = nanosPerTick / 1e9
        let sampleSize = MemoryLayout<Float>.size
        return { now, input, inputTime, _, _ in
            let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            var leftSamples: UnsafePointer<Float>?
            var rightSamples: UnsafePointer<Float>?
            var leftStride = 1
            var rightStride = 1
            var frames = Int.max
            var base = 0
            for index in 0..<buffers.count {
                let buffer = buffers[index]
                let channels = Int(buffer.mNumberChannels)
                guard channels > 0 else { continue }
                if let data = buffer.mData {
                    let count = Int(buffer.mDataByteSize) / (sampleSize * channels)
                    let samples = UnsafePointer(data.assumingMemoryBound(to: Float.self))
                    if left >= base, left < base + channels {
                        leftSamples = samples + (left - base)
                        leftStride = channels
                        frames = min(frames, count)
                    }
                    if let right, right >= base, right < base + channels {
                        rightSamples = samples + (right - base)
                        rightStride = channels
                        frames = min(frames, count)
                    }
                }
                base += channels
            }
            guard let leftSamples, frames > 0, frames != Int.max else { return }
            let stamp = inputTime.pointee
            let ticks: UInt64
            if stamp.mFlags.contains(.hostTimeValid), stamp.mHostTime != 0 {
                ticks = stamp.mHostTime
            } else if now.pointee.mFlags.contains(.hostTimeValid), now.pointee.mHostTime != 0 {
                ticks = now.pointee.mHostTime
            } else {
                ticks = mach_absolute_time()
            }
            ring.write(
                left: leftSamples, leftStride: leftStride, right: rightSamples, rightStride: rightStride, frames: frames,
                time: Double(ticks) * secondsPerTick)
        }
    }

    // MARK: Analysis queue

    private func startTimer() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + .milliseconds(10), repeating: .milliseconds(10), leeway: .milliseconds(2))
        timer.setEventHandler { [weak self] in self?.drain() }
        self.timer = timer
        queue.async { [weak self] in self?.started = ProcessInfo.processInfo.systemUptime }
        timer.resume()
    }

    /// Empties the ring, runs the beat analysis on the samples (which sends the beats to the
    /// timeline), hands the samples on, tells `onSilence` when a silence begins or ends, and reports
    /// the level and the tempo thirty times a second.
    private func drain() {
        let now = ProcessInfo.processInfo.systemUptime
        var loudest: Float = 0
        if let chunk = ring?.read() {
            lastAudio = now
            for sample in chunk.samples {
                let size = abs(sample)
                if size > loudest { loudest = size }
            }
            // `chunk.time` is the host time of the first sample: the beats come out on that clock.
            heard = pipeline.process(chunk.samples, at: chunk.time, sampleRate: sampleRate)
            sink.deliver(chunk.samples, chunk.time, sampleRate)
        }
        // One tick of the meter's window, with or without audio in it.
        peak.write(loudest)
        // Silence still arrives as buffers of zeros. No buffers at all for a second (1.5 s after
        // the start) means the tap is not running.
        let quiet = now - (lastAudio ?? started)
        let receiving = lastAudio == nil ? quiet < 1.5 : quiet < 1
        // The fast path, every 10 ms: the same answer the report below carries as `silent`, told
        // only when it changes.
        if let changed = silence.take(!receiving || heard.silent) { onSilence(changed) }
        guard statusPacer.due(at: now) else { return }
        // Without buffers the analysis stands still at its last answer: nothing is locked then, and
        // nothing plays. The loudness and the bass stay where the music left them, as in a silence.
        onStatus(
            Status(
                level: Self.meter(peak.peak), receiving: receiving, bpm: heard.bpm, locked: receiving && heard.locked,
                energy: receiving ? heard.energy : 0, loudness: heard.loudness, bass: heard.bass,
                silent: !receiving || heard.silent))
    }

    /// Peak amplitude to 0…1 over 60 dB: −60 dBFS and below is 0, full scale is 1.
    private static func meter(_ peak: Float) -> Double {
        guard peak > 0 else { return 0 }
        let decibels = 20 * log10(Double(peak))
        let scaled = (decibels + 60) / 60
        return min(1, max(0, scaled))
    }
}

// MARK: - Core Audio properties

private enum AudioHAL {
    struct Device {
        var id: AudioDeviceID
        var uid: String
        var name: String
        var sampleRate: Double
        /// Channels of each output stream.
        var streams: [Int]
    }

    struct Listened {
        var object: AudioObjectID
        var address: AudioObjectPropertyAddress
    }

    static let system = AudioObjectID(kAudioObjectSystemObject)

    static func address(
        _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    /// A property with a fixed size (a number or a plain C struct).
    static func value<T>(
        _ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
        _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, initial: T
    ) -> T? {
        var address = address(selector, scope)
        var value = initial
        var size = UInt32(MemoryLayout<T>.size)
        let status = withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0) }
        return status == noErr ? value : nil
    }

    /// A CFString property. Core Audio hands over one reference, which is released here.
    static func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0) }
        guard status == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }

    static func deviceIDs() -> [AudioDeviceID] {
        var address = address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return [] }
        let count = Int(size) / MemoryLayout<AudioDeviceID>.size
        guard count > 0 else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: count)
        let status = ids.withUnsafeMutableBytes { bytes -> OSStatus in
            guard let base = bytes.baseAddress else { return kAudioHardwareUnspecifiedError }
            return AudioObjectGetPropertyData(system, &address, 0, nil, &size, base)
        }
        guard status == noErr else { return [] }
        return Array(ids.prefix(Int(size) / MemoryLayout<AudioDeviceID>.size))
    }

    static func defaultOutputDevice() -> AudioDeviceID? {
        let id = value(system, kAudioHardwarePropertyDefaultOutputDevice, initial: AudioDeviceID(kAudioObjectUnknown))
        return id == kAudioObjectUnknown ? nil : id
    }

    /// Channels of each output stream of a device; empty for a device without outputs.
    static func outputStreams(_ device: AudioDeviceID) -> [Int] {
        var address = address(kAudioDevicePropertyStreamConfiguration, kAudioObjectPropertyScopeOutput)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        let bytes = max(Int(size), MemoryLayout<AudioBufferList>.size)
        let raw = UnsafeMutableRawPointer.allocate(byteCount: bytes, alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        raw.initializeMemory(as: UInt8.self, repeating: 0, count: bytes)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, raw) == noErr else { return [] }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        // Never read past what Core Audio wrote.
        let header = MemoryLayout<AudioBufferList>.size - MemoryLayout<AudioBuffer>.size
        let fits = max(0, (Int(size) - header) / MemoryLayout<AudioBuffer>.stride)
        var streams: [Int] = []
        for index in 0..<min(list.count, fits) { streams.append(Int(list[index].mNumberChannels)) }
        return streams
    }

    /// Devices that have at least one output channel. Sidechain's own listening device has none.
    static func outputDevices() -> [Device] {
        var found: [Device] = []
        for id in deviceIDs() {
            let streams = outputStreams(id)
            guard streams.contains(where: { $0 > 0 }), let uid = string(id, kAudioDevicePropertyDeviceUID) else { continue }
            let name = string(id, kAudioObjectPropertyName) ?? uid
            let rate = value(id, kAudioDevicePropertyNominalSampleRate, initial: Float64(0)) ?? 0
            found.append(Device(id: id, uid: uid, name: name, sampleRate: rate, streams: streams))
        }
        return found
    }

    /// The C listener, not the block one: a Swift closure becomes a new block each time it is
    /// passed to Core Audio, so `AudioObjectRemovePropertyListenerBlock` never finds the block that
    /// was added and the listener stays. A function and a client pointer are matched reliably.
    private static let listener: AudioObjectPropertyListenerProc = { _, _, _, client in
        if let client { Unmanaged<AudioHardwareObserver>.fromOpaque(client).takeUnretainedValue().notify() }
        return noErr
    }

    /// `client` is a retained `AudioHardwareObserver` that outlives the listener.
    static func listen(
        _ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope,
        _ client: UnsafeMutableRawPointer
    ) -> Listened? {
        var address = address(selector, scope)
        guard AudioObjectAddPropertyListener(object, &address, listener, client) == noErr else { return nil }
        return Listened(object: object, address: address)
    }

    static func unlisten(_ listened: Listened, _ client: UnsafeMutableRawPointer) {
        var address = listened.address
        AudioObjectRemovePropertyListener(listened.object, &address, listener, client)
    }
}
