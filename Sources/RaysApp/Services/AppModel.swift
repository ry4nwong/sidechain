import AppKit
import SwiftUI
import RaysOutput
import RaysTempo
import RaysCore
import RaysControl
import RaysEngine

@MainActor
final class AppModel: ObservableObject {
    let live = LiveState()
    let controls = LiveState()
    private var lastControlState: EngineSnapshot?
    private var previewVisible = true
    private var visibilityObservers: [NSObjectProtocol] = []
    /// While Setup covers the window the 30 Hz stage frames stay unpublished; it reopens on the current frame.
    @Published var showSetup = false {
        didSet { if !showSetup, oldValue, previewVisible { publishUI(session.snapshot) } }
    }
    /// True while the full-window scene editor replaces the main content.
    @Published private(set) var showSceneEditor = false
    @Published private(set) var editorSession: SceneEditorSession?
    /// Enlarges the window for the editor and puts it back on Save/Annulla.
    let editorWindow = EditorWindowState()
    @Published private(set) var activeCustomSceneID: UUID?
    @Published private(set) var sceneBank = SceneBank.club
    @Published private(set) var showSettings = ShowSettings()
    /// The laser looks and the pad whose look plays, republished from the session (see `AppModel+Laser.swift`).
    @Published private(set) var laserSettings = LaserSettings()
    @Published private(set) var laserPad: LaserPad?
    /// The level Auto reads in the music, republished from the session (see `AppModel+Auto.swift`).
    @Published private(set) var autoLevel = AutoLevel.quiet
    /// The laser bench window: its draft look and its Live switch.
    let laserBench = LaserBenchModel()
    let customScenes = CustomScenesStore()
    /// Show decisions (scenes, banks, presets, editor checkpoint, levels, saving). This model forwards
    /// UI events to it and republishes its state.
    let session: ShowSession
    @Published private(set) var patch: Patch { didSet { updateFaderSetup() } }
    @Published private(set) var library: ProfileLibrary { didSet { updateFaderSetup() } }
    /// Faders the patch offers on the performance panel, rebuilt only when the patch or library changes.
    @Published private(set) var faderSetup = LiveFaderSetup.classic
    @Published private(set) var prefs: Preferences
    @Published private(set) var storageErrors: [String] = []
    /// Controller layouts from Resources/Controllers and Application Support/RAYS/Controllers
    /// (user files override bundled ones by id). The Xone:K2 itself is still routed by `XoneK2`.
    private(set) var controllerProfiles: [ControllerProfile] = []
    /// True when the starting rig of a first launch could not be written to patch.json: it is shown,
    /// unconfirmed and unsaved, and Setup offers to save it.
    @Published private(set) var usingDefaultPatch = false

    let cable = DirectCableNetwork()
    let midi: MIDIService
    /// Elgato Stream Deck MK.2, driven directly (see `AppModel+StreamDeck.swift`).
    let streamDeck = StreamDeckService()
    /// The LED controller that mirrors one patched light over Bluetooth (see `AppModel+BluetoothLight.swift`).
    let bluetoothLight = BluetoothLightService()
    let xdj = XDJBeatListener()
    let midiClock = MIDIClockListener()
    /// "Listen": hears the music this Mac plays (only while that beat source is chosen) and sends
    /// its beats to the Link timeline.
    let audioTap = AudioTapListener()
    /// "rekordbox": follows the master deck of rekordbox on this Mac (only while that beat source is
    /// chosen) and sends its beats to the Link timeline (see `RekordboxListener`).
    let rekordbox = RekordboxListener()
    /// The Energy boost last sent to the engine: the listener reports thirty times a second, the
    /// engine only hears about a value that changed.
    private var sentEnergyBoost = 0.0
    /// "Hold still when the music stops" as last sent to the engine, which starts with it off.
    private var sentStillInSilence = false

    let store = ConfigStore(directory: ConfigStore.defaultDirectory)
    private let link: LinkTempoSource
    private let lightingTempo: DownbeatTempoSource
    let engine: LightEngine
    private var tapTempo = TapTempo()
    private var started = false
    private var keyMonitor: Any?
    private var sleepObservers: [NSObjectProtocol] = []
    private var cableTimer: Timer?

    init() {
        var errors: [String] = []
        var extra: [FixtureProfile] = []
        if let bundled = Bundle.main.resourceURL?.appendingPathComponent("Profiles") {
            let r = ProfileLibrary.loadProfiles(in: bundled); extra += r.profiles; errors += r.errors
        }
        let user = ProfileLibrary.loadProfiles(in: store.profilesDirectory)
        extra += user.profiles; errors += user.errors
        let lib = ProfileLibrary(extra: extra)
        var bundledControllers: [ControllerProfile] = []
        if let bundled = Bundle.main.resourceURL?.appendingPathComponent("Controllers") {
            let r = ControllerLibrary.loadProfiles(in: bundled); bundledControllers = r.profiles; errors += r.errors
        }
        let userControllers = ControllerLibrary.loadProfiles(in: store.controllersDirectory)
        errors += userControllers.errors
        let controllers = ControllerLibrary.merge(bundledControllers, userControllers.profiles)
        // First launch: the laser alone, saved unconfirmed (see `ConfigStore.launchPatch`).
        let launch = store.launchPatch(library: lib)
        let loadedPatch = launch.patch
        errors += launch.errors
        var preferencesIssue: String?
        let p = store.loadPreferences(issue: &preferencesIssue)
        if let preferencesIssue { errors.append(preferencesIssue) }
        var midiIssue: String?
        let midiMap = store.loadMIDIMap(issue: &midiIssue)
        if let midiIssue { errors.append(midiIssue) }
        if let error = ShowSession.applyAutomaticSetupIfNeeded(p, defaults: .standard, store: store) { errors.append(error) }
        library = lib
        patch = loadedPatch
        faderSetup = LiveFaderSetup(patch: loadedPatch, library: lib)
        prefs = p
        storageErrors = errors
        controllerProfiles = controllers
        let storedBPM = UserDefaults.standard.object(forKey: DefaultsKey.internalBPM) as? Double
        var tempoSources = TempoSourceRegistry.builtIn
        tempoSources.register(LinkTempoSource.descriptor)
        // Link is the only grid the app runs on; the registry keeps sources pluggable.
        link =
            tempoSources.make(id: LinkTempoSource.sourceID, bpm: storedBPM.map(TempoRange.clamp) ?? 120)
            as? LinkTempoSource ?? LinkTempoSource(bpm: storedBPM.map(TempoRange.clamp) ?? 120)
        lightingTempo = DownbeatTempoSource(source: link)
        let store = self.store
        engine = LightEngine(
            tempo: lightingTempo, transport: UDPSocket(), library: lib,
            outputDrivers: p.output.registry, outputDriverID: p.output.driverID)
        var laserIssue: String?
        let laserSettings = store.loadLaserSettings(issue: &laserIssue)
        let session = ShowSession(
            engine: engine, store: store, presets: customScenes, defaults: .standard,
            saveScheduler: DebouncedSaveScheduler(), preferences: p, showSettings: store.loadShowSettings(),
            storageErrors: errors + (laserIssue.map { [$0] } ?? []), laserSettings: laserSettings)
        self.session = session
        midi = MIDIService(map: midiMap, profiles: controllers) { [weak session] map in session?.saveMIDIMap(map) }

        // Latest-only: if the main thread stalls, it skips to the newest frame instead of
        // queueing one block per 30 Hz snapshot. DMX output is not affected.
        let snapshots = LatestMailbox<EngineSnapshot>()
        engine.onSnapshot = { [weak self] snap in
            snapshots.post(snap, on: .main) { newest in
                MainActor.assumeIsolated { self?.receiveSnapshot(newest) }
            }
        }
        engine.onPreferredNodeChanged = { [weak self] id in
            DispatchQueue.main.async { self?.rememberAutoSelectedNode(id) }
        }
        engine.setPatch(loadedPatch, library: lib)
        session.applyLaunchState()

        usingDefaultPatch = launch.unsaved
        let link = self.link
        xdj.onBeat = { beat in link.followBeat(bpm: beat.bpm, beatInBar: beat.beatWithinBar) }
        midiClock.onBeat = { bpm, beatInBar in link.followBeat(bpm: bpm, beatInBar: beatInBar) }
        // Listen: beats go from the audio analysis queue straight to Link, each with its own time.
        audioTap.timeline = link
        audioTap.offsetMs = p.audioOffsetMs
        audioTap.onUpdate = { [weak self] in self?.listenUpdated() }
        // A silence goes from the audio analysis queue straight to the engine, so the lights stop
        // with the music and not a tenth of a second later with the listener's next report.
        let engine = self.engine
        audioTap.onSilence = { silent in engine.setSilence(silent) }
        // rekordbox: beats go from its poll on the main thread to Link, each with its own time.
        rekordbox.setTimeline(link)
        rekordbox.onUpdate = { [weak self] in self?.rekordboxUpdated() }
        xdj.deck = p.xdjDeck
        session.onChange = { [weak self] in self?.publishSession() }
        session.onResetTakeover = { [weak self] action in self?.midi.resetTakeover(action) }
        session.onSceneBankChanged = { [weak self] in self?.sendFeedback() }
        session.onSceneFirstBeat = { [weak self] in self?.setFirstBeat() }
        midi.onCommand = { [weak self] command in self?.session.perform(command) }
        midi.currentValue = { [weak self] action in self?.session.controlValue(action) ?? 0 }
        streamDeck.host = self
        streamDeck.refresh(when: customScenes.objectWillChange)
        publishSession()
        session.restoreLastCustomScene()
        // Nothing moves until Play: the saved scene is ready but dark.
        session.holdUntilPlay()
    }

    /// Republishes the session's state, writing only values that changed.
    private func publishSession() {
        if prefs != session.prefs { prefs = session.prefs }
        if showSettings != session.showSettings { showSettings = session.showSettings }
        if sceneBank != session.sceneBank { sceneBank = session.sceneBank }
        if activeCustomSceneID != session.activeCustomSceneID { activeCustomSceneID = session.activeCustomSceneID }
        if storageErrors != session.storageErrors { storageErrors = session.storageErrors }
        if laserSettings != session.laserSettings { laserSettings = session.laserSettings }
        if laserPad != session.laserPad { laserPad = session.laserPad }
        if autoLevel != session.autoLevel { autoLevel = session.autoLevel }
        applyStillInSilence()
        updateStreamDeck()
    }

    private func sendFeedback() {
        midi.feedback(
            snapshot, sceneInBank: session.currentSceneIsInBank, selectedBank: session.sceneBank,
            playingBank: session.currentSceneBank, autoScenes: session.prefs.autoScenes)
    }

    private func receiveSnapshot(_ snapshot: EngineSnapshot) {
        session.snapshot = snapshot
        // Blackout always wins: a test colour from Setup ends with it.
        if snapshot.blackout { bluetoothLight.setTestColor(nil) }
        sendFeedback()
        updateStreamDeck()
        guard previewVisible else { return }
        publishUI(snapshot)
    }

    private func publishUI(_ snapshot: EngineSnapshot) {
        if !showSetup { live.snapshot = snapshot }
        // Keep 30 Hz on the stage/beat indicator, without laying out every
        // button and fader for each lighting frame.
        let stable = snapshot.controlState
        if lastControlState != stable {
            lastControlState = stable
            controls.snapshot = snapshot
        }
    }

    // MARK: Lifecycle

    func start() {
        guard !started else { return }
        started = true
        engine.start()
        let center = NSWorkspace.shared.notificationCenter
        sleepObservers.append(
            center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                self?.engine.suspend()
            })
        sleepObservers.append(
            center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                self?.engine.resume()
            })
        // Visibility affects only UI delivery. Engine, Link, beat following and MIDI keep running.
        for name in [
            NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification,
            NSWindow.didDeminiaturizeNotification, NSApplication.didHideNotification,
            NSApplication.didUnhideNotification,
        ] {
            visibilityObservers.append(
                NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.refreshPreviewVisibility() }
                })
        }
        DispatchQueue.main.async { [weak self] in self?.refreshPreviewVisibility() }
        installKeyMonitor()
        midi.start()
        streamDeck.start()
        // Bluetooth is touched here only when the light was left on.
        applyBluetoothLight()
        if prefs.beatSource.usesProDJLink { xdj.start() }
        if prefs.beatSource == .midiClock { midiClock.start() }
        if prefs.beatSource == .audio { startAudioTap() }
        if prefs.beatSource == .rekordbox { startRekordbox() }
        // Cheap local check (getifaddrs); never changes settings by itself.
        cableTimer = Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.snapshot.network.target?.fresh != true, !self.cable.busy else { return }
                self.cable.refresh()
                Task {
                    await self.cable.prepareAutomaticallyIfNeeded()
                    if self.cable.decision == .ready { self.rediscover() }
                }
            }
        }
        cableTimer?.tolerance = 0.8
    }

    private func refreshPreviewVisibility() {
        let visible =
            !NSApp.isHidden
            && NSApp.windows.contains {
                $0.isVisible && !$0.isMiniaturized && $0.occlusionState.contains(.visible)
            }
        guard visible != previewVisible else { return }
        previewVisible = visible
        if visible { publishUI(session.snapshot) }
    }

    func shutdown() {
        if session.isEditing { cancelSceneEditing(animated: false) }
        closeLaserBench()  // the bench bytes never outlive the app
        started = false
        cableTimer?.invalidate()
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        for observer in sleepObservers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        for observer in visibilityObservers { NotificationCenter.default.removeObserver(observer) }
        visibilityObservers.removeAll()
        midi.stop()
        streamDeck.stop()  // blanks the keys
        xdj.stop()
        midiClock.stop()
        audioTap.onUpdate = nil
        audioTap.stop()  // removes the tap and its private audio device; no beat is sent afterwards
        rekordbox.onUpdate = nil
        rekordbox.stop()  // gives rekordbox's task port back; no beat is sent afterwards
        applyEnergyBoost(0)
        engine.shutdown()  // synchronous zero frames + close
        bluetoothLight.shutdown()  // black once more, a short wait, then the link is dropped
        let tempo = link.capture()
        if tempo.peers == 0 && !tempo.externalClock {
            UserDefaults.standard.set(TempoRange.clamp(tempo.bpm), forKey: DefaultsKey.internalBPM)
        }
        link.close()
        session.savePreferencesNow()
    }

    // MARK: Actions

    var snapshot: EngineSnapshot { session.snapshot }

    /// Browsing banks never launches a scene or changes the shared Link tempo.
    func setSceneBank(_ bank: SceneBank) { session.setSceneBank(bank) }

    func factoryScene(_ slot: SceneID) -> CustomScene { session.factoryScene(slot) }

    /// What a pad of the selected bank shows: the user's edit or the original.
    func presetScene(_ slot: SceneID) -> CustomScene { session.presetScene(slot) }

    /// What a pad launches; nil for an untouched House pad (it plays with the live controls).
    func presetLook(_ slot: SceneID) -> CustomScene? { session.presetLook(slot) }

    var sceneBankInfo: SceneBankInfo { session.sceneBankInfo }

    /// Adds a bank starting from `origin`'s scenes and shows it.
    func addSceneBank(name: String, origin: SceneBank) { session.addSceneBank(name: name, origin: origin) }

    func renameSceneBank(_ id: SceneBank, to name: String) { session.renameSceneBank(id, to: name) }

    func deleteSceneBank(_ id: SceneBank) { session.deleteSceneBank(id) }

    func sceneTitle(_ slot: SceneID) -> String { session.sceneTitle(slot) }

    func selectScene(_ s: SceneID) { session.selectScene(s) }

    func setMaster(_ v: Double) { session.setMaster(v) }
    func setEnergy(_ v: Double) { session.setEnergy(v) }

    func setFirstBeat() {
        if let beat = lightingTempo.setDownbeat() { engine.restartScene(at: beat) }
    }
    func setSubdivision(_ s: Subdivision) { session.setSubdivision(s) }

    func blackoutOn() { session.blackoutOn() }
    func toggleBlackout() { session.toggleBlackout() }

    func toggleOutput() { session.toggleOutput() }

    func tap() {
        if let bpm = tapTempo.tap(at: ProcessInfo.processInfo.systemUptime) { engine.setTempo(bpm) }
    }

    func nudgeTempo(_ delta: Double) { engine.setTempo((snapshot.tempo.bpm + delta).rounded()) }
    func setTempo(_ bpm: Double) { engine.setTempo(bpm) }

    func setStartStopSync(_ on: Bool) { session.setStartStopSync(on) }

    /// Changes the output driver or its settings. Output is switched off first.
    func setOutput(_ settings: OutputSettings) { session.setOutput(settings) }

    func selectNode(_ id: String?) { session.selectNode(id) }

    /// Returns an error message for invalid input.
    func useManualIP(_ text: String) -> String? { session.useManualIP(text) }

    func clearManualIP() { session.clearManualIP() }

    func rediscover() { engine.rediscover() }

    /// User button only: adds the temporary 192.168.0.20 alias to the wired adapter, then searches again.
    func prepareLightNetwork() {
        Task {
            await cable.prepare()
            if cable.decision == .ready { rediscover() }
        }
    }

    func removeLightNetworkAlias() {
        Task { await cable.removeOwnedAlias() }
    }

    // MARK: Beat source

    func setBeatSource(_ source: BeatSource) {
        // Listen and rekordbox follow the music this Mac plays: which of the two it was, if either.
        let musicBefore = Self.musicSource(session.prefs.beatSource)
        let musicAfter = Self.musicSource(source)
        if source.usesProDJLink { xdj.start() } else { xdj.stop() }
        if source == .midiClock { midiClock.start() } else { midiClock.stop() }
        // `stop()` waits for the analysis queue: after it no beat from the music reaches Link.
        if source != .audio { audioTap.stop() }
        // After `stop()` the poll is gone and rekordbox is let go: no beat of it reaches Link. Both
        // stops report once more while the source they belong to is still the saved one, so Auto
        // hears from it that nothing is followed (`listenUpdated`, `rekordboxUpdated`).
        if source != .rekordbox { rekordbox.stop() }
        // Console, MIDI Clock, Listen and rekordbox feed the Link timeline as an external clock.
        // It is released for Link only, and when Listen or rekordbox is entered or left, so the
        // beats of one source never count for the other. Choosing Listen or rekordbox again while
        // it runs releases nothing.
        let external = source.usesProDJLink || source == .midiClock || source == .audio || source == .rekordbox
        if !external || musicBefore != musicAfter { link.clearExternalClock() }
        // The music's push on Energy belongs to the source that is left.
        if musicBefore != nil, musicBefore != musicAfter { applyEnergyBoost(0) }
        session.updatePreferences { $0.beatSource = source }
        if source == .audio { startAudioTap() }
        if source == .rekordbox { startRekordbox() }
    }

    /// `source` when it follows the music this Mac plays (Listen, rekordbox): those feed the Link
    /// timeline, Auto and the Energy boost, each in its own way. nil for every other source.
    private static func musicSource(_ source: BeatSource) -> BeatSource? {
        source == .audio || source == .rekordbox ? source : nil
    }

    /// The audio output "Listen" hears; nil follows the system output.
    func setAudioDevice(_ uid: String?) {
        session.updatePreferences { $0.audioDeviceUID = uid }
        if prefs.beatSource == .audio { startAudioTap() }
    }

    /// The channel pair "Listen" hears: 0 = channels 1–2, 1 = channels 3–4.
    func setAudioChannel(_ pair: Int) {
        session.updatePreferences { $0.audioChannel = pair }
        if prefs.beatSource == .audio { startAudioTap() }
    }

    /// "Light timing" for Listen and for rekordbox (one setting for both), in milliseconds
    /// (−150…150); positive = lights later.
    func setAudioOffset(_ milliseconds: Double) {
        session.updatePreferences { $0.audioOffsetMs = milliseconds }
        audioTap.offsetMs = session.prefs.audioOffsetMs
        rekordbox.offsetMs = session.prefs.audioOffsetMs
    }

    /// "Energy boost" for Listen: 0 (off) … 1.
    func setAudioEnergyAmount(_ amount: Double) {
        session.updatePreferences { $0.audioEnergyAmount = amount }
        listenUpdated()
    }

    /// "Hold still when the music stops" for Listen.
    func setStillInSilence(_ on: Bool) {
        session.updatePreferences { $0.stillInSilence = on }
        applyStillInSilence()
    }

    /// The lights hold still in a silence: the user's switch is on, Listen is the beat source and
    /// running, and the scene editor is closed (`StillInSilence.allowed`).
    var stillInSilenceAllowed: Bool {
        StillInSilence.allowed(
            switchOn: session.prefs.stillInSilence, beatSource: session.prefs.beatSource, listening: audioTap.isRunning,
            editing: session.isEditing)
    }

    /// Tells the engine whether a silence holds the lights still, when that changed. Called whenever
    /// one of its reasons may have: the preferences, the listener starting or stopping, the editor.
    private func applyStillInSilence() {
        let allowed = stillInSilenceAllowed
        guard allowed != sentStillInSilence else { return }
        sentStillInSilence = allowed
        engine.setStillInSilence(allowed)
    }

    private func startAudioTap() {
        let saved = session.prefs
        audioTap.start(deviceUID: saved.audioDeviceUID, channel: saved.audioChannel)
        applyStillInSilence()
    }

    /// The listener's report, about thirty times a second and once when it stops: the music's
    /// loudness pushes Energy while it is heard (see `musicEnergyBoost`), Auto reads its level, and
    /// a listener that stopped releases the Link timeline (its beats were the external clock).
    private func listenUpdated() {
        let saved = session.prefs
        if saved.beatSource == .audio, !audioTap.isRunning { link.clearExternalClock() }
        applyStillInSilence()
        applyEnergyBoost(musicEnergyBoost)
        // Only the selected source feeds Auto: while rekordbox is the source its bars decide the
        // level (`rekordboxUpdated`), and nothing Listen heard may speak for it.
        if saved.beatSource != .rekordbox { feedAutoScenes() }
        updateStreamDeck()
    }

    private func startRekordbox() {
        rekordbox.offsetMs = session.prefs.audioOffsetMs
        rekordbox.dropSettings = session.prefs.rekordboxDrop
        rekordbox.start()
    }

    /// rekordbox: how much bass and how much of the mids a bar needs to count towards a Drop. The
    /// track that is loaded is named again at once.
    func setRekordboxDrop(_ settings: RekordboxSections.Settings) {
        guard settings != session.prefs.rekordboxDrop else { return }
        session.updatePreferences { $0.rekordboxDrop = settings }
        rekordbox.dropSettings = settings
    }

    /// rekordbox's report, about thirty times a second while it is read and once when following
    /// stops: the part of the track pushes Energy (see `musicEnergyBoost`) and Auto takes its level.
    /// A paused deck sends no beat and the Link timeline is not released for it, so the lights keep
    /// the tempo; the timeline is released only when the source is left (`setBeatSource`).
    /// Only the selected source feeds Auto: a report that arrives while another source is chosen
    /// changes nothing.
    private func rekordboxUpdated() {
        guard session.prefs.beatSource == .rekordbox else { return }
        applyEnergyBoost(musicEnergyBoost)
        feedRekordboxAuto()
        updateStreamDeck()
    }

    private func applyEnergyBoost(_ boost: Double) {
        guard boost != sentEnergyBoost else { return }
        sentEnergyBoost = boost
        engine.setEnergyBoost(boost)
    }

    func setXDJDeck(_ deck: Int) {
        xdj.deck = deck
        xdj.restart()
        session.updatePreferences { $0.xdjDeck = deck }
    }

    func openWebConfig(_ ip: IPv4Address) {
        if let url = URL(string: "http://\(ip.description)/") { NSWorkspace.shared.open(url) }
    }

    func savePatch(_ draft: Patch) throws {
        guard draft.validate(library: library).isEmpty else {
            throw NSError(
                domain: "LightSystem", code: 1, userInfo: [NSLocalizedDescriptionKey: String(localized: "Fix the errors before saving.")])
        }
        try store.savePatch(draft)
        patch = draft
        usingDefaultPatch = false
        engine.setPatch(draft, library: library)
        session.patchDidChange()
        applyBluetoothLight()  // the mirrored light may be another one now, or gone
    }

    private func updateFaderSetup() {
        let setup = LiveFaderSetup(patch: patch, library: library)
        if setup != faderSetup { faderSetup = setup }
    }

    private func rememberAutoSelectedNode(_ id: String?) { session.rememberAutoSelectedNode(id) }

    // MARK: Saved scenes and performance controls

    func stopShow() { session.stopShow() }

    func play() { session.play() }

    func cancelPendingLaunch() { session.cancelPendingLaunch() }

    func setBuildDropHeld(_ held: Bool) { session.setBuildDropHeld(held) }

    func editPreset(_ slot: SceneID) { beginSceneEditing(session.presetDraft(slot)) }

    func resetPreset(_ slot: SceneID) { session.resetPreset(slot) }

    /// The ready-made variants of a pad of the bank on screen; empty where there are none.
    func variants(for slot: SceneID) -> [CustomScene] { session.variants(for: slot) }

    /// Puts a ready-made variant on its pad (`ShowSession.useVariant`).
    func useVariant(_ variant: CustomScene) { session.useVariant(variant) }

    func copyPreset(_ slot: SceneID) { beginSceneEditing(session.presetCopyDraft(slot)) }

    func setLevel(_ role: FixtureRole, _ value: Double) { session.setLevel(role, value) }

    func setLevel(group id: RigGroupID, _ value: Double) { session.setLevel(group: id, value) }

    func setWhiteLevel(_ value: Double) { session.setWhiteLevel(value) }

    func setAccentLevel(_ value: Double) { session.setAccentLevel(value) }

    func useCustomScene(_ scene: CustomScene, immediate: Bool = false, persist: Bool = true) {
        session.useCustomScene(scene, immediate: immediate, persist: persist)
    }

    /// Opens the full-window editor. Nothing is written until Save; the engine state is checkpointed
    /// so Annulla (or quitting) restores it exactly.
    func editRunningScene() { beginSceneEditing(session.runningSceneDraft()) }

    func beginSceneEditing(_ initial: CustomScene?) {
        guard session.beginEditing() else { return }
        let window = editorWindow
        window.prepareEnter(NSApp.windows.first { $0.isVisible && $0.isMainWindow } ?? NSApp.mainWindow)
        let bank = initial.flatMap { scene in
            scene.presetSlot == nil ? nil : customScenes.sceneBanks.first { $0.id == scene.presetBank }
        }
        editorSession = SceneEditorSession(
            initial: initial, bank: bank,
            onPreview: { [weak self] in self?.previewCustomScene($0) },
            onSave: { [weak self] in self?.finishSceneEditing($0) },
            onCancel: { [weak self] in self?.cancelSceneEditing() },
            onDirtyChange: { window.setEdited($0) })
        showSceneEditor = true
        // A scene is drawn and tried without music: nothing holds the lights still meanwhile.
        applyStillInSilence()
    }

    func previewCustomScene(_ draft: CustomScene) { session.previewCustomScene(draft) }

    func finishSceneEditing(_ draft: CustomScene) {
        guard session.finishEditing(draft) else { return }
        closeEditor(animated: true)
        applyStillInSilence()
    }

    func cancelSceneEditing(animated: Bool = true) {
        guard session.isEditing else { return }
        closeEditor(animated: animated)
        session.cancelEditing()
        applyStillInSilence()
    }

    private func closeEditor(animated: Bool) {
        editorSession?.close()
        editorSession = nil
        showSceneEditor = false
        editorWindow.restore(animated: animated)
    }

    func deleteCustomScene(_ scene: CustomScene) { session.deleteCustomScene(scene) }

    // MARK: Keyboard

    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.handleKey(event) ? nil : event
        }
    }

    /// Esc = blackout. Space = output. 1…n = the n pads the selected bank shows. B = blackout.
    /// R = lighting downbeat.
    private func handleKey(_ event: NSEvent) -> Bool {
        if event.keyCode == 53 {  // Escape: engage blackout, let sheets still close
            blackoutOn()
            return false
        }
        let mods = event.modifierFlags.intersection([.command, .control, .option])
        guard mods.isEmpty, !showSetup, !showSceneEditor else { return false }
        if let responder = NSApp.keyWindow?.firstResponder, responder is NSText { return false }
        if event.keyCode == 49 { toggleOutput(); return true }
        guard let ch = event.charactersIgnoringModifiers?.lowercased() else { return false }
        if ch == "r" { if !event.isARepeat { setFirstBeat() }; return true }
        if ch == "b" { toggleBlackout(); return true }
        if let n = Int(ch), (1...SceneID.allCases.count).contains(n) {
            // A number without a pad in this bank (4–6 in the EDM bank) does nothing, quietly:
            // passed on, macOS would answer it with its alert sound.
            if let pad = sceneBankInfo.pad(key: n) { selectScene(pad) }
            return true
        }
        return false
    }
}

extension CustomScenesStore: ScenePresetStore {}
