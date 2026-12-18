import Foundation
import RaysOutput
import RaysTempo
import RaysCore

/// The 30 Hz lighting engine: tempo in, scenes and choreography, DMX out through an `OutputDriver`, snapshots to the UI.
///
/// `@unchecked Sendable`: every mutable stored property is owned by the serial `queue`. Public
/// methods only enqueue work on it (or `queue.sync` for shutdown and tests); the timer, the
/// driver's receive callback and the driver itself run on it. The two callbacks below are the
/// exception: they may be set from any thread and are guarded by `callbackLock`.
public final class LightEngine: @unchecked Sendable {
    public static let frameRate = 30.0
    /// Light is rendered this far ahead of the Link beat to cover Art-Net + fixture processing.
    public static let outputLatency: TimeInterval = 0.040
    /// Energy changes are smoothed with this time constant (no jumps from a fader flick).
    public static let energySmoothing: TimeInterval = 0.4
    /// The momentary accent auto-releases after this long; it needs a fresh press to fire again.
    public static let accentMaxHold: TimeInterval = 2
    public static let accentRelease: TimeInterval = 0.08
    /// Stillness: when the music stops the lights ease to the still glow over this long…
    public static let stillFadeIn: TimeInterval = 0.3
    /// …and back to the scene over this long when it returns.
    public static let stillFadeOut: TimeInterval = 0.08
    /// Level of the still glow, 0…1 before the masters.
    public static let stillLevel = 0.22
    /// A group darker than this has no hue to remember for the glow.
    static let stillColorThreshold = 0.02
    /// Seconds over which the scene's own brightness is remembered for the ceiling of the still glow.
    static let stillPeakMemory = 4.0
    /// From this much stillness on, a laser look is not lit.
    static let stillLaserCutoff = 0.5

    public let queue = DispatchQueue(label: "io.github.gasparoff.rays.engine", qos: .userInteractive)
    /// Receives every snapshot, on `queue`: hop to the main thread yourself (see `LatestMailbox`).
    /// Safe to set from any thread, also while the engine runs.
    public var onSnapshot: ((EngineSnapshot) -> Void)? {
        get { callbackLock.withLock { snapshotHandler } }
        set { callbackLock.withLock { snapshotHandler = newValue } }
    }
    /// The driver auto-selected a node; called on `queue`. Safe to set from any thread.
    public var onPreferredNodeChanged: ((String?) -> Void)? {
        get { callbackLock.withLock { preferredNodeHandler } }
        set { callbackLock.withLock { preferredNodeHandler = newValue } }
    }
    /// Guards only the two handlers above, which the app sets from the main thread. Held just to
    /// copy a reference, never while a handler runs.
    private let callbackLock = NSLock()
    private var snapshotHandler: ((EngineSnapshot) -> Void)?
    private var preferredNodeHandler: ((String?) -> Void)?

    private let tempo: TempoSource
    private var output: OutputDriver
    private let transport: DatagramTransport
    private let interfaces: () -> [NetworkInterface]
    private let clock: () -> TimeInterval
    private var baseLibrary: ProfileLibrary
    private var timer: DispatchSourceTimer?
    /// Output safety: armed, request, blackout, diagnostic, running. Decides; the engine does the I/O.
    private var gate = OutputGate()
    private let outputActivity = OutputActivity()

    private var sequencer = SceneSequencer()
    private var lastScene: SceneID = .ambra
    private var params = SceneParameters()
    private var smoothedEnergy = 0.5
    /// 0…1 added to the Energy fader before smoothing (see `setEnergyBoost`). Never saved, never in the snapshot.
    private var energyBoost = 0.0
    /// The listener hears nothing (see `setSilence`), and silence holds the lights still (see
    /// `setStillInSilence`). Both off until the app says otherwise.
    private var silent = false
    private var stillInSilence = false
    /// 0 = the scene as it is, 1 = the still glow; eased between the two in `advanceStillness`.
    private var stillness = 0.0
    /// Per group of the frame (`cache.rig`): the hue the scene last gave it, brightest channel at 1;
    /// black = none yet. Sized when the patch changes, written in place on the frame path.
    private var stillHues: [LightColor] = []
    /// The brightest any light of the scene was lately (see `stillPeakMemory`): the still glow is never
    /// brighter than that, so a scene that keeps the lights very low stays that low in silence.
    private var stillPeak = 0.0
    private var lastTick: TimeInterval?
    private var master = 0.8
    private var levels = ShowSettings() {
        didSet { rebuildMixLocked() }
    }
    /// Live direct commands on groups (colour, flash, solo, mute). Never saved.
    private var overrides = GroupOverrides() {
        didSet { rebuildMixLocked() }
    }
    /// `levels.masters` and `overrides` by group position, rebuilt when either changes, so the frame
    /// reads arrays instead of looking group ids up.
    private var mix = GroupMix(ids: RigFrame.black.groups.map(\.id), masters: ShowSettings().masters)
    private var lastSocketAttempt: TimeInterval = -.infinity
    private var patch = Patch.empty
    private var patchIssues: [PatchIssue] = []
    private var patchConfirmed = false
    /// Patch-derived data for the frame (rig, groups, preview-only lights), rebuilt only when the patch
    /// or library changes.
    private var cache = PatchCache()
    /// Guards only `lookRig`, so looks can be compiled for the current rig off the engine queue.
    private let rigLock = NSLock()
    /// Copy of `cache.rig.spatial`, written on `queue` when the patch changes and read from any thread.
    private var lookRig = SpatialRig.classic
    /// Network part of the snapshot, refreshed at a low rate or when something changed.
    private var network = NetworkStatus()
    private var networkRefreshedAt: TimeInterval = -.infinity
    private var networkWasOpen = false
    /// Set by user actions that change the network selection: refresh on the next snapshot.
    private var networkDirty = true
    private var framesSent: UInt64 = 0
    private var accentOn = false
    private var accentStart: TimeInterval = 0
    private var accentReleaseFrom: TimeInterval?
    private struct PreviewState {
        var sequencer: SceneSequencer
        var params: SceneParameters
        var energy: Double
        var levels: ShowSettings
        var scene: SceneID
    }
    private var previewState: PreviewState?
    private var restoreFrom: RigFrame?
    private var restoreStart: TimeInterval = 0
    private var previewBlendActive = false
    private var externalGrid = false
    /// The look every patched laser renders; nil = none (profile defaults).
    private var laserLook: LaserLook?
    /// A look waiting for the queued scene to start (see `setLaserLook`); read only while `hasQueuedLaserLook`.
    private var queuedLaserLook: LaserLook?
    private var hasQueuedLaserLook = false
    /// Raw control bytes from the laser bench: they replace the look's while set.
    private var laserBench: [UInt8]?
    /// Per patched fixture: the last scene colour of its group that was not dark, so a laser keeps its
    /// colour between hits. Reset when the patch changes.
    private var laserColors: [LightColor] = []
    /// Per patched fixture: this frame's control bytes (nil without control channels). Kept between
    /// frames so only the lasers' own bytes are allocated each frame.
    private var laserControls: [[UInt8]?] = []
    /// The patched fixture mirrored to a light outside the DMX wire, and where its colour goes each
    /// frame (see `setMirror`). The sink is only ever called on `queue`.
    private var mirrorFixture: UUID?
    private var mirrorSink: (@Sendable (RGB8) -> Void)?
    /// Index of the mirrored fixture in `cache.slots`, and so in the frame's visuals; nil when it is not
    /// in the shown patch. Looked up when the patch or the mirror changes, never per frame.
    private var mirrorSlot: Int?
    private let runsTimer: Bool

    /// `runsTimer: false` lets tests drive frames manually with `stepForTesting()`.
    public init(
        tempo: TempoSource, transport: DatagramTransport,
        interfaces: @escaping () -> [NetworkInterface] = NetworkInterface.current,
        library: ProfileLibrary = ProfileLibrary(),
        clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        runsTimer: Bool = true,
        outputDrivers: OutputDriverRegistry = .builtIn,
        outputDriverID: String = OutputDriverRegistry.defaultDriverID
    ) {
        self.runsTimer = runsTimer
        self.tempo = tempo
        self.transport = transport
        self.interfaces = interfaces
        self.output = outputDrivers.make(id: outputDriverID, transport: transport, interfaces: interfaces)
        self.baseLibrary = library
        self.clock = clock
        rebuildPatchCacheLocked()
        observeOutputDriver()
    }

    // MARK: Lifecycle

    public func start() { queue.async { self.startLocked() } }

    private func startLocked() {
        guard gate.start() else { return }
        outputActivity.update(active: gate.wantsOutput)
        lastSocketAttempt = clock()
        output.open(queue: queue, now: clock)
        output.forcePoll(now: clock())
        networkDirty = true
        guard runsTimer else { return }
        let t = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
        t.schedule(deadline: .now(), repeating: 1 / Self.frameRate, leeway: .milliseconds(2))
        t.setEventHandler { [weak self] in self?.tick() }
        timer = t
        t.resume()
    }

    /// `effects` comes from the gate's stop transition (black frames while still armed).
    private func stopLocked(_ effects: OutputGate.Effects) {
        perform(effects)
        // No frame follows: the mirrored light must not stay on its last colour.
        mirrorSink?(.black)
        timer?.cancel()
        timer = nil
        output.close()
        networkDirty = true
        outputActivity.stop()
    }

    /// System sleep: zero frames, stop timer and socket. Armed state is kept for wake.
    public func suspend() {
        queue.async {
            guard let effects = self.gate.suspend() else { return }
            self.stopLocked(effects)
            let now = self.clock(), t = self.tempo.capture()
            let (readiness, target) = self.currentReadinessLocked()
            self.publish(
                self.snapshotLocked(
                    visuals: [], now: now, beat: self.musicalBeat(t), tempo: t,
                    readiness: readiness, target: target, sending: false))
        }
    }

    /// Wake: rebind socket (interfaces may have changed) and rediscover immediately.
    public func resume() {
        queue.async {
            guard self.gate.resume() else { return }
            self.startLocked()
        }
    }

    /// App termination: synchronously send zero frames, disarm and close.
    public func shutdown() {
        queue.sync { stopLocked(gate.shutdown()) }
    }

    // MARK: Controls (thread-safe, applied on the engine queue)

    /// Requests a scene on the grid (see `SceneTransition`). `immediate` replaces the scene with
    /// no fade (launch restore).
    public func setScene(_ s: SceneID, immediate: Bool = false) {
        queue.async {
            if immediate {
                let look = self.sequencer.look
                self.sequencer = SceneSequencer(scene: s, rate: self.params.subdivision.rate)
                self.sequencer.setLook(look)
                self.lastScene = s
                return
            }
            let t = self.tempo.capture()
            self.sequencer.request(s, beat: self.musicalBeat(t), now: self.clock(), gridTrusted: self.gridTrusted(t))
        }
    }

    /// Requests a scene with its custom look (nil = plain preset). Another bank's scene launches on
    /// the grid even in the same slot. Edits within a bank update its running look without restarting.
    /// The look (program included) is compiled here, off the 30 Hz path.
    public func setScene(_ s: SceneID, look scene: CustomScene?, immediate: Bool = false) {
        let compiled = scene.map(compiledLook)
        queue.async {
            let look = self.current(compiled)
            if immediate {
                self.sequencer = SceneSequencer(scene: s, rate: self.params.subdivision.rate)
                self.sequencer.setLook(look)
                self.lastScene = s
                return
            }
            let t = self.tempo.capture()
            self.sequencer.request(s, look: look, beat: self.musicalBeat(t), now: self.clock(), gridTrusted: self.gridTrusted(t))
        }
    }

    /// The local tempo owner captured the press and made it a downbeat. Reconcile that local
    /// grid correction before setting the running scene's origin, so the following tick cannot
    /// mistake the user command for an unrelated timeline jump. Output latency remains unchanged.
    public func restartScene(at beat: Double) {
        guard beat.isFinite else { return }
        queue.async {
            let t = self.tempo.capture(), now = self.clock()
            self.sequencer.advance(beat: self.musicalBeat(t), bpm: t.bpm, now: now, gridTrusted: self.gridTrusted(t))
            self.sequencer.restartCurrentScene(at: beat)
        }
    }

    /// Resolve cancellation on the engine queue; a launch which already started is left alone.
    public func cancelPendingScene(onCancel: @escaping @MainActor @Sendable (SceneID, CustomScene?) -> Void) {
        queue.async {
            guard self.sequencer.cancelPendingScene() else { return }
            let scene = self.sequencer.targetScene ?? self.lastScene
            let look = self.sequencer.currentSceneLook
            DispatchQueue.main.async { onCancel(scene, look) }
        }
    }

    /// Dedicated DJ gesture follows real Link beats even if the other scenes
    /// have been slowed down. The user's movement-rate setting is preserved.
    public func setBuildDropGesture(_ held: Bool, look: CustomScene? = nil) {
        let compiled = look.map(compiledLook)
        queue.async {
            let t = self.tempo.capture()
            self.sequencer.request(
                held ? .aurora : .respiro, look: self.current(compiled), beat: self.musicalBeat(t), now: self.clock(),
                gridTrusted: self.gridTrusted(t), rateOverride: 1, forceRestart: true)
        }
    }

    /// Dark at once with no fade: the show waits for Play (used at launch).
    public func stopNow() {
        queue.async { self.sequencer.stopNow() }
    }

    /// Fades to black over one beat and clears the scene until a scene is chosen again.
    public func stop() {
        queue.async {
            let t = self.tempo.capture()
            self.sequencer.stop(beat: self.musicalBeat(t), now: self.clock(), gridTrusted: self.gridTrusted(t))
        }
    }

    public func beginScenePreview() {
        queue.async {
            guard self.previewState == nil else { return }
            self.previewState = PreviewState(
                sequencer: self.sequencer, params: self.params,
                energy: self.smoothedEnergy, levels: self.levels,
                scene: self.lastScene)
            self.restoreFrom = nil
        }
    }

    public func finishScenePreview(restore: Bool) {
        queue.async {
            guard let before = self.previewState else { return }
            self.previewState = nil
            guard restore else { return }
            let now = self.clock(), tempo = self.tempo.capture()
            var from = self.rigFrame(now: now, beat: self.musicalBeat(tempo), tempo: tempo)
            if !self.previewBlendActive { self.scaleByGroupMasters(&from) }
            self.sequencer = before.sequencer
            self.params = before.params
            self.smoothedEnergy = before.energy
            self.levels = before.levels
            self.lastScene = before.scene
            self.restoreFrom = from
            self.restoreStart = now
        }
    }

    /// Changes the look of the running scene (live editing). Stop stays black; fading-out scenes keep theirs.
    public func setCustomScene(_ scene: CustomScene?) {
        let look = scene.map(compiledLook)
        queue.async { self.sequencer.setLook(self.current(look)) }
    }

    /// Live edit of the running custom scene: updates its look, or launches `s` with it if the show is
    /// stopped. Decided on the engine queue from the sequencer itself: a UI snapshot that still says
    /// "stopped" just after a launch must never request the scene again (that re-arms a phrase scene).
    public func setCustomScene(_ scene: CustomScene, relaunchingIfStoppedAs s: SceneID) {
        let compiled = compiledLook(scene)
        queue.async {
            let look = self.current(compiled)
            guard self.sequencer.isStopped else { self.sequencer.setLook(look); return }
            let t = self.tempo.capture()
            self.sequencer.request(s, look: look, beat: self.musicalBeat(t), now: self.clock(), gridTrusted: self.gridTrusted(t))
        }
    }

    public func setMaster(_ v: Double) { queue.async { self.master = clamp01(v) } }
    public func setEnergy(_ v: Double) { queue.async { self.params.energy = clamp01(v) } }

    /// "Music drives Energy": 0…1 that the music adds on top of the Energy fader (the Listen beat
    /// source sends the bass energy it hears, about ten times a second). The lights and the laser are
    /// rendered with `fader + boost`, limited to 1 and smoothed like a fader move. The fader itself,
    /// its saved value and `EngineSnapshot.energy` do not change. 0 switches it off.
    public func setEnergyBoost(_ v: Double) { queue.async { self.energyBoost = clamp01(v) } }

    /// The listener hears nothing (`true`) or hears sound again (`false`). Alone it changes nothing:
    /// the lights hold still only while `setStillInSilence` is on too. Callable from any thread, also
    /// straight from the audio analysis queue.
    public func setSilence(_ silent: Bool) { queue.async { self.silent = silent } }

    /// "Hold still when the music stops". While on and `setSilence(true)`, every group eases over
    /// `stillFadeIn` to a steady glow at `stillLevel` in the hue the scene last gave it, with no white,
    /// and laser looks are not lit; the scene is back `stillFadeOut` after the sound. Stop stays dark, and
    /// Blackout, the masters, the group commands, the accent and setup tests work as always. Off by default.
    public func setStillInSilence(_ on: Bool) { queue.async { self.stillInSilence = on } }

    public func setSubdivision(_ s: Subdivision, immediate: Bool = false) {
        queue.async {
            self.params.subdivision = s
            if immediate {
                let look = self.sequencer.look
                self.sequencer = SceneSequencer(scene: self.sequencer.targetScene ?? self.lastScene, rate: s.rate)
                self.sequencer.setLook(look)
            } else {
                self.sequencer.setRate(s.rate, beat: self.musicalBeat(self.tempo.capture()), now: self.clock())
            }
        }
    }

    public func setLevel(_ role: FixtureRole, _ v: Double) { queue.async { self.levels.setLevel(role, v) } }
    /// Master of any rig group (ADR 0005).
    public func setLevel(group id: RigGroupID, _ v: Double) { queue.async { self.levels.setLevel(group: id, v) } }
    public func setShowSettings(_ show: ShowSettings) { queue.async { self.levels = show } }
    public func setWhiteLevel(_ v: Double) { queue.async { self.levels.whiteLevel = clamp01(v) } }

    public func setAccentLevel(_ v: Double) { queue.async { self.levels.accentLevel = clamp01(v) } }

    /// Momentary warm COB hit on every fixture: `true` on press, `false` on release. Ignored
    /// during blackout; auto-releases after `accentMaxHold`.
    public func setAccent(_ on: Bool) {
        queue.async {
            let now = self.clock()
            if on {
                guard !self.gate.blackout else { return }
                self.accentOn = true
                self.accentStart = now
                self.accentReleaseFrom = nil
            } else if self.accentOn {
                self.accentOn = false
                self.accentReleaseFrom = now
            }
        }
    }

    // MARK: Group direct commands (ADR 0005)
    //
    // Performance state layered on the scene in a fixed order (see `GroupMix`); blackout always wins
    // over every one of them, and none of them arms the output or touches strobe/program channels.

    /// Replaces the group's colour, keeping the scene's intensity shape; nil gives the scene's colour back.
    public func setGroupColor(_ color: LightColor?, for id: RigGroupID) {
        queue.async { self.overrides.colors[id] = color.map { LightColor($0.r, $0.g, $0.b).clamped } }
    }

    /// Momentary full-on of a group: `true` on press, `false` on release. Ignored during blackout,
    /// and released by blackout, so leaving blackout never flashes.
    public func setGroupFlash(_ on: Bool, for id: RigGroupID) {
        queue.async {
            if on {
                guard !self.gate.blackout else { return }
                self.overrides.flashing.insert(id)
            } else {
                self.overrides.flashing.remove(id)
            }
        }
    }

    /// While any group is soloed, every group that is not is dark.
    public func setGroupSolo(_ on: Bool, for id: RigGroupID) {
        queue.async {
            if on { self.overrides.soloed.insert(id) } else { self.overrides.soloed.remove(id) }
        }
    }

    public func setGroupMute(_ on: Bool, for id: RigGroupID) {
        queue.async {
            if on { self.overrides.muted.insert(id) } else { self.overrides.muted.remove(id) }
        }
    }

    /// Drops every colour override, flash, solo and mute.
    public func clearGroupOverrides() { queue.async { self.overrides = GroupOverrides() } }

    // MARK: Laser
    //
    // A laser is a patched fixture whose profile has `.control` channels. Its bytes come from a
    // `LaserLook`, rendered every frame (see `laserControlsLocked`); blackout always wins.

    /// The look every patched laser renders from now on; nil sends the profile defaults. While a scene
    /// is queued for the grid the look waits and starts with it, so the laser changes on the same beat as
    /// the lights; otherwise it is used from the next frame (live edits).
    public func setLaserLook(_ look: LaserLook?) {
        queue.async {
            self.queuedLaserLook = look
            self.hasQueuedLaserLook = true
        }
    }

    /// The laser bench: raw control bytes (`bytes[0]` = channel 1) that replace the look's for every
    /// patched laser while set, also with the show stopped. Blackout still zeroes everything, and master 0
    /// or the group at 0 still closes the on/off channels. nil returns to the look.
    public func setLaserBench(_ bytes: [UInt8]?) { queue.async { self.laserBench = bytes } }

    // MARK: Mirror

    /// Mirrors one patched fixture to a light outside the DMX wire. Every tick `sink` gets the
    /// colour the engine composed for that fixture (master, group fader, Energy, overrides, Stop
    /// and Blackout already applied), or black when lights are not wanted. Called on the engine
    /// queue: it must return at once. Pass a nil sink to stop.
    ///
    /// Lights are wanted while the output is asked for or armed (no DMX interface is needed for
    /// that), the patch is valid and confirmed and the engine runs. A nil `id`, or one that is not in
    /// the patch, is black. When the engine stops (sleep, quit) the sink gets black once more.
    /// This call itself never calls a sink, neither the new one nor the one it replaces.
    public func setMirror(fixture id: UUID?, sink: (@Sendable (RGB8) -> Void)?) {
        queue.async {
            self.mirrorFixture = id
            self.mirrorSink = sink
            self.mirrorSlot = self.mirrorSlotLocked()
        }
    }

    /// Set by the beat-source owner while an external grid (XDJ / Beat Link) drives the Link
    /// timeline. With it, or with Link peers, scene changes are quantised.
    public func setExternalBeatGrid(_ on: Bool) { queue.async { self.externalGrid = on } }

    public func setBlackout(_ on: Bool) {
        queue.async { self.perform(self.gate.setBlackout(on)) }
    }

    /// Brief static check using the same validated patch and socket as the show. If output was
    /// off it is armed for the test and black frames + disarm follow; if it was on, the show resumes.
    /// Ignored during blackout: blackout always wins, so a test never lights a blacked-out rig.
    public func runDiagnostic(_ color: LightColor, duration: TimeInterval = 5, target: DiagnosticTarget = .all) {
        queue.async {
            let effects = self.gate.startDiagnostic(
                color, target: target, duration: duration, now: self.clock(),
                ready: self.currentReadinessLocked().0 == .ready)
            self.perform(effects)
        }
    }

    public func cancelDiagnostic() { queue.async { self.perform(self.gate.endDiagnostic()) } }

    public func setTempo(_ bpm: Double) { queue.async { self.tempo.setTempo(bpm) } }
    public func setStartStopSync(_ on: Bool) { queue.async { self.tempo.setStartStopSync(on) } }

    public func setArmed(_ on: Bool) {
        queue.async {
            let ready = on && self.currentReadinessLocked().0 == .ready
            self.perform(self.gate.setOutput(on, ready: ready))
        }
    }

    /// Restore a saved output request even before the node is discovered. Validation is
    /// still checked on every frame. Explicit off cancels both active and pending output.
    public func setOutputRequested(_ on: Bool) {
        if !on { setArmed(false); return }
        queue.async { self.gate.restoreRequest() }
    }

    public func setPatch(_ newPatch: Patch, library: ProfileLibrary? = nil) {
        queue.async {
            // Black frames go out on the old patch, before it is replaced.
            self.perform(self.gate.patchChanged())
            if let library { self.baseLibrary = library }
            self.patch = newPatch
            self.patchIssues = newPatch.validate(library: self.baseLibrary)
            self.patchConfirmed = newPatch.isConfirmed(library: self.baseLibrary)
            self.rebuildPatchCacheLocked()
            self.networkDirty = true
        }
    }

    public func selectNode(_ identity: String?) {
        queue.async {
            self.perform(self.gate.destinationChanged())
            self.output.select(identity: identity)
            self.networkDirty = true
        }
    }

    public func setManualIP(_ ip: IPv4Address?) {
        queue.async {
            self.perform(self.gate.destinationChanged())
            self.output.manualIP = ip
            if ip != nil { self.output.preferredIdentity = nil }
            self.output.forcePoll(now: self.clock())
            self.networkDirty = true
        }
    }

    /// Switches the output driver. Output is disarmed first (black frames on the old driver),
    /// so changing the driver never turns lights on.
    public func useOutputDriver(_ id: String, registry: OutputDriverRegistry) {
        queue.async {
            self.perform(self.gate.destinationChanged())
            self.outputActivity.update(active: false)
            self.output.close()
            self.output = registry.make(id: id, transport: self.transport, interfaces: self.interfaces)
            self.observeOutputDriver()
            self.lastSocketAttempt = -.infinity
            if self.gate.running, !self.gate.suspended {
                self.lastSocketAttempt = self.clock()
                self.output.open(queue: self.queue, now: self.clock)
                self.output.forcePoll(now: self.clock())
            }
            self.networkDirty = true
        }
    }

    public var outputDriverID: String { sync { output.driverID } }

    /// Forwards the driver's auto-selected node to `onPreferredNodeChanged` without retaining the engine.
    private func observeOutputDriver() {
        output.onPreferredIdentityChanged = { [weak self] id in self?.onPreferredNodeChanged?(id) }
    }

    public func setPreferredIdentity(_ identity: String?) {
        queue.async {
            self.output.preferredIdentity = identity
            self.networkDirty = true
        }
    }

    public func rediscover() {
        queue.async {
            self.reopenSocketIfNeeded(now: self.clock(), force: true)
            self.output.forcePoll(now: self.clock())
            self.networkDirty = true
        }
    }

    private func reopenSocketIfNeeded(now: TimeInterval, force: Bool = false) {
        guard gate.running, !gate.suspended, !output.isOpen,
            force || now - lastSocketAttempt >= output.reopenInterval
        else { return }
        lastSocketAttempt = now
        output.open(queue: queue, now: clock)
        if output.isOpen { output.forcePoll(now: now) }
    }

    /// Runs one frame synchronously (tests).
    public func stepForTesting() { queue.sync { tick() } }

    public func sync<T>(_ body: () -> T) -> T { queue.sync(execute: body) }

    // MARK: Frame

    /// Whether DMX can be sent to `target` (the driver's target for the patch universes, looked up once).
    private func readinessLocked(target: OutputTarget?) -> OutputReadiness {
        if patch.fixtures.isEmpty { return .noPatch }
        if let issue = patchIssues.first { return .invalidPatch(issue.message) }
        if !patchConfirmed { return .notConfirmed }
        if !output.isOpen { return .socketUnavailable(output.socketError ?? String(localized: "Output closed")) }
        guard let target else { return .noDevice }
        if target.verified && !target.fresh { return .noDevice }
        // Patch universes are unique: every one must be among the target's.
        if !cache.universes.allSatisfy({ target.universes.contains($0) }) { return .noMatchingUniverse }
        return .ready
    }

    /// Readiness and target right now, for actions outside the frame.
    private func currentReadinessLocked() -> (OutputReadiness, OutputTarget?) {
        let target = output.target(now: clock(), patchUniverses: cache.universes)
        return (readinessLocked(target: target), target)
    }

    /// Where black frames may go: a validated patch on an open output with a known (even stale) target.
    static func blackFrameTarget(_ readiness: OutputReadiness, _ target: OutputTarget?) -> OutputTarget? {
        switch readiness {
        case .ready, .noDevice, .noMatchingUniverse: return target
        case .noPatch, .invalidPatch, .notConfirmed, .socketUnavailable: return nil
        }
    }

    /// Carries out what the gate decided, outside a frame: black frames go to the current target.
    private func perform(_ effects: OutputGate.Effects) {
        if effects.contains(.sendBlack) {
            let (readiness, target) = currentReadinessLocked()
            sendBlackFramesLocked(to: Self.blackFrameTarget(readiness, target))
        }
        if effects.contains(.killAccent) {
            accentOn = false
            accentReleaseFrom = nil
            if !overrides.flashing.isEmpty { overrides.flashing.removeAll() }
        }
        if effects.contains(.renderNow) { tick() }
    }

    private var showsRealPatch: Bool { !patch.fixtures.isEmpty && patchIssues.isEmpty }

    private func gridTrusted(_ t: TempoSnapshot) -> Bool { t.peers > 0 || t.externalClock || externalGrid }

    /// Link beat plus the output lead; non-finite values are ignored by the sequencer.
    private func musicalBeat(_ t: TempoSnapshot) -> Double {
        let bpm = t.bpm.isFinite && t.bpm > 0 ? t.bpm : 120
        return t.beat + Self.outputLatency * bpm / 60
    }

    private func accentEnvelope(now: TimeInterval) -> Double {
        if accentOn {
            if now - accentStart < Self.accentMaxHold { return 1 }
            accentOn = false
            accentReleaseFrom = accentStart + Self.accentMaxHold
        }
        guard let from = accentReleaseFrom else { return 0 }
        let k = 1 - (now - from) / Self.accentRelease
        if k <= 0 || !k.isFinite { accentReleaseFrom = nil; return 0 }
        return min(1, k)
    }

    /// Every group lit, or one segment / COB of every multi-segment / multi-COB group (the classic centre).
    private func diagnosticFrame(_ c: LightColor, _ target: DiagnosticTarget) -> RigFrame {
        let rgb = LightColor(c.r, c.g, c.b)
        var f = cache.rig.black
        for g in f.groups.indices {
            let rgbCount = f.groups[g].light.rgb.count, cobCount = f.groups[g].light.cob.count
            switch target {
            case .all:
                f.groups[g].light = RoleFrame(rgb: Array(repeating: rgb, count: rgbCount), cob: Array(repeating: c.w, count: cobCount))
            case .segment(let i):
                if rgbCount > 1, (0..<rgbCount).contains(i) { f.groups[g].light.rgb[i] = rgb }
            case .cob(let k):
                if cobCount > 1, (0..<cobCount).contains(k) { f.groups[g].light.cob[k] = c.w }
            }
        }
        return f
    }

    /// Scene/diagnostic frame for this tick, accent applied (blackout is applied by the composer).
    private func rigFrame(now: TimeInterval, beat: Double, tempo t: TempoSnapshot) -> RigFrame {
        let dt = lastTick.map { now - $0 } ?? 0
        lastTick = now
        let energyTarget = clamp01(params.energy + energyBoost)
        if dt > 0 { smoothedEnergy += (energyTarget - smoothedEnergy) * (1 - exp(-dt / Self.energySmoothing)) }
        if !smoothedEnergy.isFinite { smoothedEnergy = energyTarget }
        advanceStillness(dt: dt)
        sequencer.advance(beat: beat, bpm: t.bpm, now: now, gridTrusted: gridTrusted(t))
        if let s = sequencer.targetScene { lastScene = s }
        previewBlendActive = false
        if let test = gate.diagnostic { return diagnosticFrame(test.color, test.target) }
        // Custom looks and program tracks are rendered inside the sequencer layers (fades, Stop).
        var rig = sequencer.render(beat: beat, energy: smoothedEnergy, now: now, rig: cache.rig.spatial)
        holdStill(&rig, dt: dt)
        let accent = accentEnvelope(now: now) * levels.accentLevel
        if accent > 0 {
            // Deliberately above Stop: a blinder hit out of a stopped, dark room is a classic move.
            for g in rig.groups.indices { rig.groups[g].light.cob = rig.groups[g].light.cob.map { max($0, accent) } }
        }
        if let from = restoreFrom {
            scaleByGroupMasters(&rig)
            let progress = min(1, max(0, (now - restoreStart) / 0.3))
            rig = from.mixed(with: rig, progress * progress * (3 - 2 * progress))
            previewBlendActive = true
            if progress >= 1 { restoreFrom = nil }
        }
        return rig
    }

    /// Moves `stillness` towards 1 while silence holds the lights still, towards 0 otherwise: linear in
    /// time, `stillFadeIn` up and `stillFadeOut` down. Runs every frame, also during a setup test.
    private func advanceStillness(dt: TimeInterval) {
        guard dt > 0, dt.isFinite else { return }
        if silent && stillInSilence {
            stillness = min(1, stillness + dt / Self.stillFadeIn)
        } else {
            stillness = max(0, stillness - dt / Self.stillFadeOut)
        }
    }

    /// Stillness on the scene frame, before the accent and the group commands.
    ///
    /// Remembers each group's hue while the scene plays freely (`stillness` 0), from frames brighter
    /// than `stillColorThreshold`; a group that has none yet takes its first one even while still, so a
    /// scene started in silence gives the glow its colour. Then mixes the frame towards the still frame
    /// by `stillness`: every RGB segment at `stillLevel` (or at the scene's own recent peak when that is
    /// lower, see `stillPeak`) in its group's hue, white and COBs at 0. A
    /// group without a hue takes the mean of the others, and is dark when there is none. With no scene
    /// playing (Stop) the still frame is dark. Everything is written in place: nothing is allocated.
    private func holdStill(_ rig: inout RigFrame, dt: TimeInterval) {
        let remembered = min(rig.groups.count, stillHues.count)
        // How bright the scene itself is: falls slowly while it plays freely, only rises while still
        // (a scene started in silence shows what it reaches within its first beats).
        var brightest = 0.0
        for group in rig.groups {
            for c in group.light.rgb { brightest = max(brightest, c.peak) }
        }
        if !brightest.isFinite { brightest = 0 }
        let kept = stillness <= 0 && dt > 0 ? stillPeak * exp(-dt / Self.stillPeakMemory) : stillPeak
        stillPeak = max(brightest, kept.isFinite ? kept : 0)
        for g in 0..<remembered where stillness <= 0 || stillHues[g].peak <= 0 {
            var r = 0.0, green = 0.0, b = 0.0, brightest = 0.0
            for c in rig.groups[g].light.rgb {
                r += c.r
                green += c.g
                b += c.b
                brightest = max(brightest, c.peak)
            }
            let top = max(r, green, b)
            if brightest >= Self.stillColorThreshold, top.isFinite, top > 0 {
                stillHues[g] = LightColor(r / top, green / top, b / top)
            }
        }
        guard stillness > 0 else { return }
        let level = sequencer.targetScene == nil ? 0 : min(Self.stillLevel, stillPeak)
        var r = 0.0, green = 0.0, b = 0.0
        for g in 0..<remembered {
            r += stillHues[g].r
            green += stillHues[g].g
            b += stillHues[g].b
        }
        let top = max(r, green, b)
        let shared = top > 0 ? LightColor(r / top, green / top, b / top).scaled(level) : .black
        for g in rig.groups.indices {
            let glow = g < remembered && stillHues[g].peak > 0 ? stillHues[g].scaled(level) : shared
            for i in rig.groups[g].light.rgb.indices {
                rig.groups[g].light.rgb[i] = rig.groups[g].light.rgb[i].mixed(with: glow, stillness)
            }
            for i in rig.groups[g].light.cob.indices { rig.groups[g].light.cob[i] *= 1 - stillness }
        }
    }

    /// Masters and overrides resolved against the group order of the frames (`cache.rig`).
    private func rebuildMixLocked() {
        mix = GroupMix(ids: cache.rig.spatial.groups.map(\.id), masters: levels.masters, overrides: overrides)
    }

    /// A look compiled for the current rig; callable from any thread.
    private func compiledLook(_ scene: CustomScene) -> SceneLook {
        SceneLook(scene, rig: rigLock.withLock { lookRig })
    }

    /// On `queue`: a look compiled just before a layout change is compiled again for the current rig.
    private func current(_ look: SceneLook?) -> SceneLook? {
        guard let look, look.rig != cache.rig.spatial else { return look }
        return SceneLook(look.source, rig: cache.rig.spatial)
    }

    /// Multiplies each group of `frame` by its master (preview restore blend).
    private func scaleByGroupMasters(_ frame: inout RigFrame) {
        for g in frame.groups.indices {
            frame.groups[g].light = frame.groups[g].light.scaled(mix.master(of: frame.groups[g].id, at: g))
        }
    }

    /// Output scale of a fixture in group `g`. The diagnostic ignores group masters and overrides; during
    /// the restore blend the frames already carry the group masters.
    private func outputScale(group g: Int, diagnostic: Bool) -> Double {
        diagnostic ? master : mix.scale(group: g, master: master, groupMaster: !previewBlendActive)
    }

    /// Brightness of its group above which a `.followScene` look lights the laser.
    static let laserFollowThreshold = 0.05
    /// A scene colour darker than this has no hue to follow (see `LaserLook.nearestColor`): the last
    /// brighter one is kept.
    static let laserColorThreshold = 0.02

    /// Control bytes of this frame for the real patch, index-aligned with `patch.fixtures`; empty when
    /// the patch has no laser. Also starts a look that waited for its scene.
    ///
    /// For each fixture with control channels: the bench bytes while the bench is on (the composer
    /// still applies blackout and the scale gate); otherwise the look rendered with the tick's beat, the
    /// smoothed Energy and the colour of the fixture's group. The look is lit while a scene plays (never
    /// after Stop, not even during its fade), the fixture's output scale is above 0 and its gate allows
    /// it: `.always`, or `.followScene` with the group brighter than `laserFollowThreshold`. A look is
    /// not lit while silence holds the lights still (`stillness` at `stillLaserCutoff` or above). During
    /// a setup test the test frame decides instead of the scene and of stillness: the laser is lit only
    /// where the test lights its group. Without a look there are no control bytes: the profile defaults
    /// go out.
    private func laserControlsLocked(rig: RigFrame, beat: Double, diagnostic: Bool) -> [[UInt8]?] {
        if hasQueuedLaserLook, sequencer.pendingScene == nil {
            laserLook = queuedLaserLook
            queuedLaserLook = nil
            hasQueuedLaserLook = false
        }
        guard cache.hasControls, showsRealPatch else { return [] }
        let playing = diagnostic || sequencer.targetScene != nil
        let heldStill = !diagnostic && stillness >= Self.stillLaserCutoff
        // What the still glow adds to a group's brightness on its way in: a look that follows the
        // scene must follow the scene, not the glow that silence fades in over a dark moment.
        let glow = diagnostic || sequencer.targetScene == nil ? 0 : stillness * min(Self.stillLevel, stillPeak)
        for i in cache.controlProfiles.indices {
            guard let profile = cache.controlProfiles[i] else { continue }
            if let bench = laserBench {
                laserControls[i] = bench
                continue
            }
            guard let look = laserLook else {
                laserControls[i] = nil
                continue
            }
            let light = Self.light(of: rig, at: cache.groups[i], id: cache.groupIDs[i])
            var r = 0.0, g = 0.0, b = 0.0, brightness = 0.0
            for c in light.rgb {
                r += c.r
                g += c.g
                b += c.b
                brightness = max(brightness, c.peak)
            }
            for w in light.cob { brightness = max(brightness, w * levels.whiteLevel) }
            if !light.rgb.isEmpty {
                let n = Double(light.rgb.count)
                let color = LightColor(r / n, g / n, b / n)
                if color.isFinite, color.peak >= Self.laserColorThreshold { laserColors[i] = color }
            }
            let scale = outputScale(group: cache.groups[i], diagnostic: diagnostic)
            let follows = diagnostic || look.gate == .followScene
            let lit =
                playing && !heldStill && scale > 0 && !gate.blackout
                && (!follows || brightness - glow > Self.laserFollowThreshold)
            laserControls[i] = look.bytes(
                profile: profile, beat: beat, energy: smoothedEnergy, sceneColor: laserColors[i], lit: lit)
        }
        return laserControls
    }

    /// `groups[i]` is fixture i's group index in the frame and in `mix`, `ids[i]` its id (see `PatchCache`).
    /// `controls` are the fixtures' control bytes (lasers), empty for a patch without any.
    private func compose(
        _ p: Patch, groups: [Int], ids: [RigGroupID], rig: RigFrame, diagnostic: Bool, controls: [[UInt8]?] = []
    ) -> [PortAddress: [UInt8]] {
        // Apply white brightness after crossfades too, so zero always silences COBs immediately.
        let lv = groups.indices.map { i -> FixtureLevels in
            let light = Self.light(of: rig, at: groups[i], id: ids[i])
            return FixtureLevels(rgb: light.rgb, cob: light.cob.map { $0 * levels.whiteLevel })
        }
        let scales = groups.map { outputScale(group: $0, diagnostic: diagnostic) }
        return DMXComposer.compose(
            patch: p, library: baseLibrary, levels: lv, scales: scales, controls: controls, blackout: gate.blackout)
    }

    private static let noLight = RoleFrame(rgb: [], cob: [])

    /// The light of group `id`, expected at index `g` (the frame follows the rig); a frame in another
    /// order is matched by id, and a group the frame lacks is dark.
    @inline(__always)
    private static func light(of frame: RigFrame, at g: Int, id: RigGroupID) -> RoleFrame {
        if g >= 0, g < frame.groups.count, frame.groups[g].id == id { return frame.groups[g].light }
        if let j = frame.index(of: id) { return frame.groups[j].light }
        return noLight
    }

    private func tick() {
        let now = clock()
        reopenSocketIfNeeded(now: now)
        perform(gate.expireDiagnostic(now: now))
        output.pollIfDue(now: now)
        // One tempo capture, one target and one readiness per frame: output, black frames and the
        // snapshot all describe the same instant.
        let t = tempo.capture()
        let beat = musicalBeat(t)
        var rig = rigFrame(now: now, beat: beat, tempo: t)
        let diagnostic = gate.isTesting
        // Colour overrides and flashes, after the scene and before the masters; blackout still wins.
        if !diagnostic { mix.apply(to: &rig) }

        var sending = false
        let target = output.target(now: now, patchUniverses: cache.universes)
        let readiness = readinessLocked(target: target)
        if gate.frame(ready: readiness == .ready).contains(.sendBlack) {
            // Stop transmitting until validation passes again, but retain the user's request.
            sendBlackFramesLocked(to: Self.blackFrameTarget(readiness, target))
        }
        let controls = laserControlsLocked(rig: rig, beat: beat, diagnostic: diagnostic)
        let real =
            showsRealPatch
            ? compose(patch, groups: cache.groups, ids: cache.groupIDs, rig: rig, diagnostic: diagnostic, controls: controls) : [:]
        if gate.armed, let target {
            sending = output.sendDMX(real, to: target)
            if sending { framesSent &+= 1 }
        }
        let shadowFrames = compose(
            cache.shadow, groups: cache.shadowGroups, ids: cache.shadowIDs, rig: rig, diagnostic: diagnostic)
        let visuals = visualsLocked(real: real, shadow: shadowFrames, live: gate.armed && sending)
        if let sink = mirrorSink { sink(mirrorColorLocked(visuals)) }
        publish(
            snapshotLocked(
                visuals: visuals, now: now, beat: beat, tempo: t, readiness: readiness, target: target, sending: sending))
    }

    /// Patch-derived data for the frame. Rebuilt by `rebuildPatchCacheLocked` when the patch or library changes.
    private struct PatchCache {
        /// One preview fixture, already in display order.
        struct Slot {
            var previewOnly: Bool
            var id: String
            var label: String
            var profileID: String
            var profile: FixtureProfile?
            var port: PortAddress?
            var role: FixtureRole
            /// Group index in the layout: the display order.
            var group: Int
            var groupID: RigGroupID
            var position: StagePoint
            /// The group's drawing hints, for the stage.
            var rotation: Double
            var scale: Double
            var universe: Int
            var address: Int
            /// A patched fixture whose profile has control channels: the preview gets its composed bytes.
            var hasControls = false
        }
        /// Groups, frame sizes and fixture positions of the patch (ADR 0005).
        var rig = PatchRig.classic
        /// Each real fixture's group index in the frame and in `mix`, and its group id.
        var groups: [Int] = []
        var groupIDs: [RigGroupID] = []
        /// Preview-only lights of the groups the real patch leaves empty; composed into a buffer that is never sent.
        var shadow = Patch.empty
        var shadowGroups: [Int] = []
        var shadowIDs: [RigGroupID] = []
        var universes: [PortAddress] = []
        /// The layout differs from the classic preset at its classic positions.
        var freeLayout = false
        /// Real fixtures (when the patch is shown), then preview-only ones, sorted by group in layout order.
        var slots: [Slot] = []
        /// Per real fixture: its profile when it has control channels (a laser), else nil.
        var controlProfiles: [FixtureProfile?] = []
        /// Some real fixture has control channels.
        var hasControls = false
    }

    private func rebuildPatchCacheLocked() {
        let shown = showsRealPatch
        let rig = PatchRig(patch: patch, library: baseLibrary)
        let shadow = rig.shadow(occupied: shown)
        var c = PatchCache()
        c.rig = rig
        c.groups = rig.fixtureGroups
        c.groupIDs = rig.fixtureGroups.map { rig.layout.groups[$0].id }
        c.shadow = shadow.patch
        c.shadowGroups = shadow.groups
        c.shadowIDs = shadow.groups.map { rig.layout.groups[$0].id }
        c.universes = patch.universes
        c.freeLayout = !rig.isClassic || rig.layout.groups.map(\.position) != RigLayout.classic.groups.map(\.position)
        func slots(_ p: Patch, groups: [Int], positions: [StagePoint]?, previewOnly: Bool) -> [PatchCache.Slot] {
            let lib = p.library(base: baseLibrary)
            return p.fixtures.enumerated().map { i, f in
                let group = rig.layout.groups[groups[i]]
                let profile = lib.profile(id: f.profileID)
                return PatchCache.Slot(
                    previewOnly: previewOnly, id: previewOnly ? "preview-\(group.id.rawValue)" : f.id.uuidString,
                    label: f.label, profileID: f.profileID, profile: profile,
                    port: PortAddress(f.universe), role: Self.role(of: group), group: groups[i], groupID: group.id,
                    position: positions?[i] ?? group.position, rotation: group.rotation, scale: group.scale,
                    universe: f.universe, address: f.address,
                    hasControls: !previewOnly && profile?.hasControls == true)
            }
        }
        let realLibrary = patch.library(base: baseLibrary)
        c.controlProfiles = patch.fixtures.map { fixture in
            realLibrary.profile(id: fixture.profileID).flatMap { $0.hasControls ? $0 : nil }
        }
        c.hasControls = c.controlProfiles.contains { $0 != nil }
        laserColors = Array(repeating: .black, count: patch.fixtures.count)
        laserControls = Array(repeating: nil, count: patch.fixtures.count)
        stillHues = Array(repeating: .black, count: rig.black.groups.count)
        stillPeak = 0
        let all =
            (shown ? slots(patch, groups: c.groups, positions: rig.fixturePositions, previewOnly: false) : [])
            + slots(shadow.patch, groups: shadow.groups, positions: nil, previewOnly: true)
        c.slots = all.enumerated().sorted { ($0.element.group, $0.offset) < ($1.element.group, $1.offset) }.map(\.element)
        let moved = rig.spatial != cache.rig.spatial
        cache = c
        mirrorSlot = mirrorSlotLocked()
        if moved {
            // Looks are compiled for one rig: compile the playing ones again, off the 30 Hz path.
            sequencer.retarget(rig.spatial)
            previewState?.sequencer.retarget(rig.spatial)
            restoreFrom = nil
            rigLock.withLock { lookRig = rig.spatial }
        }
        rebuildMixLocked()
    }

    /// The classic role of a group: its own for a classic id, otherwise the third of the stage it stands in.
    static func role(of group: RigGroup) -> FixtureRole {
        if let role = FixtureRole(groupID: group.id) { return role }
        let x = group.position.x
        return x < 1.0 / 3 ? .left : (x > 2.0 / 3 ? .right : .center)
    }

    /// Preview fixtures decoded from the composed bytes: `real` for patched ones, `shadow` for the rest.
    private func visualsLocked(real: [PortAddress: [UInt8]], shadow: [PortAddress: [UInt8]], live: Bool) -> [FixtureVisual] {
        var visuals: [FixtureVisual] = []
        visuals.reserveCapacity(cache.slots.count)
        for slot in cache.slots {
            let frames = slot.previewOnly ? shadow : real
            let levels =
                slot.profile.flatMap { pr in
                    slot.port.flatMap { frames[$0] }.map { DMXComposer.decode(profile: pr, universe: $0, address: slot.address) }
                } ?? .off
            var channels: [UInt8] = []
            if slot.hasControls, let profile = slot.profile, let universe = slot.port.flatMap({ real[$0] }) {
                // The bytes as composed for the wire: the stage draws the laser from them.
                let start = slot.address - 1, end = start + profile.footprint
                if start >= 0, end <= universe.count { channels = Array(universe[start..<end]) }
            }
            visuals.append(
                FixtureVisual(
                    id: slot.id, label: slot.label, profileID: slot.profileID, role: slot.role, universe: slot.universe,
                    address: slot.address, rgb: levels.rgb, cob: levels.cob,
                    status: slot.previewOnly ? .previewOnly : (live ? .live : .off), group: slot.groupID,
                    position: slot.position, appearance: slot.profile?.appearance, channels: channels,
                    rotation: slot.rotation, scale: slot.scale))
        }
        return visuals
    }

    /// Where the mirrored fixture stands in `cache.slots`; nil without one or when it is not in the shown patch.
    private func mirrorSlotLocked() -> Int? {
        guard let id = mirrorFixture?.uuidString else { return nil }
        return cache.slots.firstIndex { !$0.previewOnly && $0.id == id }
    }

    /// The mirrored fixture's colour in this frame's `visuals` (index-aligned with `cache.slots`): the
    /// mean of its RGB segments as decoded from the bytes composed for DMX, so every fader, override,
    /// Stop and Blackout is already in it. White and COB levels are left out. Black when the fixture is
    /// not in the shown patch, has no RGB channel, or lights are not wanted: output neither asked for
    /// nor armed, patch not confirmed, or the engine stopped (sleep, quit).
    private func mirrorColorLocked(_ visuals: [FixtureVisual]) -> RGB8 {
        guard let i = mirrorSlot, i < visuals.count, gate.running, gate.wantsOutput, showsRealPatch, patchConfirmed
        else { return .black }
        let rgb = visuals[i].rgb
        guard !rgb.isEmpty else { return .black }
        var r = 0.0, g = 0.0, b = 0.0
        for c in rgb {
            r += c.r
            g += c.g
            b += c.b
        }
        let n = Double(rgb.count)
        return RGB8(red: r / n, green: g / n, blue: b / n)
    }

    /// Zero frames, three times. Only called when the gate disarms an armed output.
    private func sendBlackFramesLocked(to target: OutputTarget?) {
        guard let target else { return }
        let zeros = DMXComposer.compose(patch: patch, library: baseLibrary, levels: [], scales: [], blackout: true)
        for _ in 0..<3 { output.sendDMX(zeros, to: target) }
    }

    private func snapshotLocked(
        visuals: [FixtureVisual], now: TimeInterval, beat: Double, tempo t: TempoSnapshot,
        readiness: OutputReadiness, target: OutputTarget?, sending: Bool
    ) -> EngineSnapshot {
        var s = EngineSnapshot()
        s.scene = lastScene
        s.pendingScene = sequencer.pendingScene
        s.pendingSceneBank = sequencer.pendingSceneBank
        s.pendingIsDownbeat = sequencer.pendingIsDownbeat
        s.pendingProgress = sequencer.pendingProgress(beat: beat, now: now)
        s.stopped = sequencer.isStopped
        s.stopFading = sequencer.isStopFading(beat: beat, now: now)
        s.isDemo = !showsRealPatch
        s.master = master
        s.energy = params.energy
        s.subdivision = sequencer.isRateLocked ? .one : params.subdivision
        s.movementLocked = sequencer.isRateLocked
        s.patternBeat = sequencer.patternBeat(beat: beat)
        s.sceneLook = sequencer.currentSceneLook
        s.sceneBeatAnchor = sequencer.currentSceneBeatAnchor
        s.laserLookID = laserLook?.id
        s.still = silent && stillInSilence
        s.levels = levels
        s.accentLevel = levels.accentLevel
        s.accentActive = (accentOn || accentReleaseFrom != nil) && !gate.blackout
        s.blackout = gate.blackout
        s.armed = gate.armed
        s.outputRequested = gate.requested
        s.sending = sending
        s.framesSent = framesSent
        s.suspended = gate.suspended
        s.isTesting = gate.isTesting
        s.tempo = t
        s.gridTrusted = gridTrusted(t)
        s.readiness = readiness
        s.fixtures = visuals
        s.freeLayout = cache.freeLayout
        s.network = networkLocked(now: now, target: target)
        return s
    }

    /// Node lists and localized diagnosis are rebuilt every `networkRefreshInterval`, after user
    /// actions that change the selection, and as soon as a cheap field (target, selection, errors) changes.
    static let networkRefreshInterval: TimeInterval = 0.5

    private func networkLocked(now: TimeInterval, target: OutputTarget?) -> NetworkStatus {
        let elapsed = now - networkRefreshedAt
        let changed =
            network.target != target || network.selectedID != output.preferredIdentity
            || network.manualIP != output.manualIP || network.socketError != output.socketError
            || network.pollError != output.pollError || network.sendError != output.sendError
            || networkWasOpen != output.isOpen
        guard networkDirty || changed || !(0..<Self.networkRefreshInterval).contains(elapsed) else { return network }
        var net = NetworkStatus()
        net.nodes = output.nodes(now: now)
        net.selectedID = output.preferredIdentity
        net.manualIP = output.manualIP
        net.target = target
        net.interfaces = output.interfaces
        net.socketError = output.socketError
        net.pollError = output.pollError
        net.sendError = output.sendError
        net.diagnosis = output.diagnosis(now: now)
        network = net
        networkRefreshedAt = now
        networkWasOpen = output.isOpen
        networkDirty = false
        return net
    }

    private func publish(_ s: EngineSnapshot) {
        // This follows output intent, not window visibility. Keep it through outages,
        // blackout and Stop (which still transmit DMX), and release it when output is off.
        outputActivity.update(active: gate.running && (s.outputRequested || s.armed))
        onSnapshot?(s)
    }
}
