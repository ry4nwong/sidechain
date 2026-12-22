import Foundation
import RaysOutput
import RaysCore
import RaysControl

/// The show decisions behind the app's controls: which scene or look a pad, the bank or a MIDI
/// command launches, preset editing, the scene editor's checkpoint, soft-takeover resets and
/// which preferences get saved. Foundation only, so it runs in `swift test` against fakes;
/// `AppModel` forwards UI events here and publishes the resulting state for SwiftUI.
@MainActor
public final class ShowSession {
    /// State the editor restores on cancel, and the state saved while the editor is open.
    struct EditorBackup {
        var scene: SceneID
        var energy: Double
        var subdivision: Subdivision
        var show: ShowSettings
        var custom: CustomScene?
        var laserPad: LaserPad?
    }

    public private(set) var prefs: Preferences { didSet { onChange?() } }
    public private(set) var showSettings: ShowSettings { didSet { onChange?() } }
    public private(set) var sceneBank: SceneBank { didSet { onChange?() } }
    public private(set) var activeCustomSceneID: UUID? { didSet { onChange?() } }
    public private(set) var storageErrors: [String] { didSet { onChange?() } }
    /// The laser looks and their pad assignments (`laser.json`).
    public private(set) var laserSettings: LaserSettings { didSet { onChange?() } }
    /// The pad whose laser look is applied: the last pad started. nil for a personal scene (default look).
    /// A change is reported like the other published state, so the Laser panel follows the pad.
    public private(set) var laserPad: LaserPad? { didSet { if laserPad != oldValue { onChange?() } } }
    /// The look the engine was last given (also while the editor previews a draft).
    public private(set) var previewedCustom: CustomScene?
    /// Latest engine frame, set by the app for every snapshot.
    public var snapshot = EngineSnapshot()

    /// Called after any published value above changes.
    public var onChange: (() -> Void)?
    /// Soft takeover: a control moved on screen (or a new look) must be picked up again by its fader.
    public var onResetTakeover: ((ControlAction?) -> Void)?
    /// The selected bank changed: controller LEDs need fresh feedback.
    public var onSceneBankChanged: (() -> Void)?
    /// MIDI asked for a lighting downbeat (the tempo source lives in the app).
    public var onSceneFirstBeat: (() -> Void)?

    private let engine: ShowEngine
    private let store: ShowStateStore
    private let presets: ScenePresetStore
    private let defaults: UserDefaults
    private let saveScheduler: SaveScheduling
    private var editorBackup: EditorBackup?
    private var handlingMIDI = false
    private var buildIsHeld = false
    private var sceneCommandID = UUID()
    /// The look the engine was last given, to send only changes; `laserLookSent` is false until the first one.
    private var sentLaserLook: LaserLook?
    private var laserLookSent = false
    /// `laserSettings` changed since they were last written.
    private var laserDirty = false

    /// Auto: the level the music is at, read from every report of the Listen beat source (or given by
    /// rekordbox, see `feedAutoLevel`), also while Auto is off (Setup shows it on its meter). Reported
    /// like the other published state.
    public private(set) var autoLevel: AutoLevel = .quiet { didSet { if autoLevel != oldValue { onChange?() } } }
    private var auto: AutoScenes
    /// Auto is on and the pad of `autoLevel` has still to be started: Auto was switched on without
    /// music, came on from the last run, or the level changed while the show was paused or edited.
    private var autoWaiting: Bool
    /// Music was heard in the last report to `feedAutoScenes`, or the source of the last report to
    /// `feedAutoLevel` followed a track.
    private var autoHearing = false
    /// Stop, Pause or the launch hold was the last show command. The engine's snapshot says the
    /// same a frame later; until then Auto must not start a pad over it.
    private var showHeld = false

    public init(
        engine: ShowEngine, store: ShowStateStore, presets: ScenePresetStore, defaults: UserDefaults,
        saveScheduler: SaveScheduling, preferences: Preferences, showSettings: ShowSettings, storageErrors: [String] = [],
        laserSettings: LaserSettings = LaserSettings()
    ) {
        self.engine = engine
        self.store = store
        self.presets = presets
        self.defaults = defaults
        self.saveScheduler = saveScheduler
        self.prefs = preferences
        self.showSettings = showSettings
        self.storageErrors = storageErrors
        self.laserSettings = laserSettings.sanitized
        self.auto = AutoScenes(thresholds: preferences.autoThresholds)
        self.autoWaiting = preferences.autoScenes
        let saved = SceneBank(rawValue: defaults.string(forKey: DefaultsKey.sceneBank) ?? "")
        self.sceneBank = saved.flatMap { id in presets.sceneBanks.contains { $0.id == id } ? id : nil } ?? .club
    }

    // MARK: Launch

    /// First launch only: writes the preferences the app starts with, so the choice is on disk.
    /// On a fresh install these are the starting defaults (`Preferences()`: "Listen" as the beat
    /// source). Preferences that were already saved keep their beat source and deck: nothing is
    /// chosen over a saved choice.
    /// Returns the message to show when the preferences could not be written.
    public static func applyAutomaticSetupIfNeeded(
        _ prefs: Preferences, defaults: UserDefaults, store: ShowStateStore
    ) -> String? {
        guard !defaults.bool(forKey: DefaultsKey.automaticSetup) else { return nil }
        defaults.set(true, forKey: DefaultsKey.automaticSetup)
        do { try store.savePreferences(prefs) } catch { return preferencesSaveError(error) }
        return nil
    }

    /// Puts the saved show on the engine with no fade. The patch must already be set.
    public func applyLaunchState() {
        let p = prefs
        engine.setScene(p.scene, immediate: true)
        startLaserPad(LaserPad(bank: .house, slot: p.scene))
        engine.setMaster(p.master)
        engine.setEnergy(p.energy)
        engine.setSubdivision(p.subdivision, immediate: true)
        engine.setStartStopSync(p.startStopSync)
        applyArtNetSelection(p)
        engine.setOutputRequested(p.outputEnabled)
        if p.blackout { engine.setBlackout(true) }
        engine.setShowSettings(showSettings)
    }

    /// Relaunches the custom scene or edited preset that was playing at quit, if it still exists.
    /// A pad of a slot its bank no longer shows (the EDM bank had six pads) is not brought back:
    /// Play then starts the pad that stands in for the saved slot.
    public func restoreLastCustomScene() {
        guard let raw = defaults.string(forKey: DefaultsKey.customScene), let id = UUID(uuidString: raw),
            let saved = presets.scene(id: id) ?? FactoryScenes.scene(id: id, banks: presets.sceneBanks)
        else { return }
        if let slot = saved.presetSlot, let bank = presets.sceneBanks.first(where: { $0.id == saved.presetBank }),
            bank.pad(for: slot) != slot
        {
            return
        }
        applyCustomScene(saved, immediate: true)
    }

    // MARK: Banks and scenes

    /// Browsing banks never launches a scene or changes the shared Link tempo. Unknown banks are ignored.
    public func setSceneBank(_ bank: SceneBank) {
        guard presets.sceneBanks.contains(where: { $0.id == bank }) else { return }
        sceneBank = bank
        defaults.set(bank.rawValue, forKey: DefaultsKey.sceneBank)
        onSceneBankChanged?()
    }

    /// The bank of the scene that is playing: nil when stopped, not yet launched or a personal scene.
    public var currentSceneBank: SceneBank? {
        guard !snapshot.stopped, snapshot.sceneBeatAnchor != nil else { return nil }
        if let custom = snapshot.sceneLook { return custom.presetSlot == nil ? nil : custom.presetBank }
        return .house
    }

    public var currentSceneIsInBank: Bool { currentSceneBank == sceneBank }

    /// The selected bank's name and origin (House if it has just been removed).
    public var sceneBankInfo: SceneBankInfo { presets.sceneBanks.first { $0.id == sceneBank } ?? .house }

    /// The pad of the selected bank that plays when `slot` is asked for: the slot itself when the
    /// bank shows it, otherwise the pad that stands in for it (the EDM bank shows four of the six).
    /// Everything below that takes a slot of the selected bank goes through this first, so
    /// `prefs.scene`, `laserPad` and the saved edits only ever name a pad the bank shows.
    public func pad(for slot: SceneID) -> SceneID { sceneBankInfo.pad(for: slot) }

    /// The pad's original scene in the selected bank.
    public func factoryScene(_ slot: SceneID) -> CustomScene { FactoryScenes.scene(for: pad(for: slot), in: sceneBankInfo) }

    /// The scene a pad of the selected bank shows and opens in the editor: the user's edit or the original.
    public func presetScene(_ slot: SceneID) -> CustomScene {
        presets.preset(pad(for: slot), bank: sceneBank) ?? factoryScene(slot)
    }

    /// What a pad of the selected bank launches: the user's edit, the factory look, or nil for an
    /// untouched House pad, which plays as it always has (keeping the live Energy, speed and levels).
    public func presetLook(_ slot: SceneID) -> CustomScene? {
        if let edit = presets.preset(pad(for: slot), bank: sceneBank) { return edit }
        return sceneBank == .house ? nil : factoryScene(slot)
    }

    public func sceneTitle(_ slot: SceneID) -> String { presetScene(slot).name }

    /// The user starts a pad of the selected bank (screen, keyboard, MIDI, Stream Deck). Auto goes off.
    public func selectScene(_ s: SceneID) {
        endAutoScenes()
        startPad(s)
    }

    /// Starts a pad of the selected bank: its edited look, the bank's factory look or the plain House
    /// scene, with the pad's laser look. Shared by the user's press and by Auto. A slot the bank does
    /// not show starts the pad that stands in for it.
    private func startPad(_ slot: SceneID) {
        let s = pad(for: slot)
        sceneCommandID = UUID()
        buildIsHeld = false
        showHeld = false
        if let modified = presetLook(s) {
            applyCustomScene(modified)
            return
        }
        activeCustomSceneID = nil
        previewedCustom = nil
        defaults.removeObject(forKey: DefaultsKey.customScene)
        prefs.scene = s
        if s == .aurora || s == .respiro {
            prefs.subdivision = .one
            engine.setSubdivision(.one, immediate: false)
        }
        // Scene and look together: the outgoing custom scene keeps its own look while it fades.
        engine.setScene(s, look: nil, immediate: false)
        startLaserPad(LaserPad(bank: sceneBank, slot: s))
        scheduleSave()
    }

    /// The user starts a scene by its look (a personal scene). Auto goes off.
    public func useCustomScene(_ scene: CustomScene, immediate: Bool = false, persist: Bool = true) {
        endAutoScenes()
        applyCustomScene(scene, immediate: immediate, persist: persist)
    }

    /// Puts a look on the engine: a pad's look, a personal scene, an editor draft or the scene restored
    /// at launch. Auto stays as it is.
    private func applyCustomScene(_ scene: CustomScene, immediate: Bool = false, persist: Bool = true) {
        sceneCommandID = UUID()
        showHeld = false
        let clean = scene.sanitized
        let changedBase = previewedCustom?.base != clean.base || previewedCustom?.id != clean.id
        // Editor previews call this every 100 ms during a gesture. Each published write invalidates every
        // view observing the model even when the value is unchanged, so write only real changes.
        if activeCustomSceneID != clean.id { activeCustomSceneID = clean.id }
        var nextPrefs = prefs
        nextPrefs.scene = clean.base
        nextPrefs.energy = clean.energy
        nextPrefs.subdivision = clean.subdivision
        if nextPrefs != prefs { prefs = nextPrefs }
        if changedBase || immediate {
            engine.setScene(clean.base, look: clean, immediate: immediate)
        } else {
            engine.setCustomScene(clean, relaunchingIfStoppedAs: clean.base)
        }
        startLaserPad(Self.laserPad(of: clean))
        engine.setEnergy(clean.energy)
        if previewedCustom?.subdivision != clean.subdivision || immediate {
            engine.setSubdivision(clean.subdivision, immediate: immediate)
        }
        var nextShow = showSettings
        nextShow.masters.merge(clean.masters) { $1 }
        if nextShow != showSettings { showSettings = nextShow }
        engine.setShowSettings(nextShow)
        previewedCustom = clean
        onResetTakeover?(nil)
        if persist {
            defaults.set(clean.id.uuidString, forKey: DefaultsKey.customScene)
            scheduleSave()
        }
    }

    /// At launch the show stays dark until Play: the saved scene and look are loaded but not started.
    public func holdUntilPlay() {
        sceneCommandID = UUID()
        buildIsHeld = false
        showHeld = true
        engine.stopNow()
    }

    /// Starts the current scene (with its look) again after launch or Stop, on the beat like a pad.
    /// Does nothing while a scene is playing or queued.
    ///
    /// With Auto on and music heard, the scene that starts is the pad of the music's level now.
    public func play() {
        guard snapshot.stopped, snapshot.pendingScene == nil else { return }
        if prefs.autoScenes, autoHearing, editorBackup == nil {
            autoWaiting = false
            startPad(prefs.autoScenePads[autoLevel])
        } else if let look = previewedCustom {
            sceneCommandID = UUID()
            buildIsHeld = false
            showHeld = false
            engine.setScene(look.base, look: look, immediate: false)
        } else {
            startPad(prefs.scene)
        }
    }

    /// Stop: fades to dark and turns Auto off, so Play brings back the scene that was playing.
    public func stopShow() {
        if prefs.autoScenes {
            endAutoScenes()
            scheduleSave()
        }
        pauseShow()
    }

    /// Pause: fades to dark like Stop and leaves Auto as it is. Auto starts nothing while the show
    /// is paused; Play goes on with the music.
    public func pauseShow() {
        sceneCommandID = UUID()
        buildIsHeld = false
        showHeld = true
        engine.stop()
    }

    /// Cancels a launch still waiting for the grid. The engine reports what keeps playing; that
    /// becomes the saved scene unless another scene command or the editor came in meanwhile.
    public func cancelPendingLaunch() {
        let commandID = UUID()
        sceneCommandID = commandID
        engine.cancelPendingScene { [weak self] scene, look in
            guard let self, self.sceneCommandID == commandID, self.editorBackup == nil else { return }
            self.prefs.scene = scene
            self.previewedCustom = look
            self.activeCustomSceneID = look?.id
            self.startLaserPad(look.map(Self.laserPad(of:)) ?? LaserPad(bank: .house, slot: scene))
            if let id = look?.id {
                self.defaults.set(id.uuidString, forKey: DefaultsKey.customScene)
            } else {
                self.defaults.removeObject(forKey: DefaultsKey.customScene)
            }
            self.scheduleSave()
        }
    }

    /// Held = Build (aurora), released = Drop (respiro), each with the bank's edited look if any.
    /// The gesture is the user's choice of scene: Auto goes off.
    public func setBuildDropHeld(_ held: Bool) {
        guard held || buildIsHeld else { return }
        endAutoScenes()
        sceneCommandID = UUID()
        buildIsHeld = held
        showHeld = false
        let slot: SceneID = held ? .aurora : .respiro
        let modified = presetLook(slot)
        activeCustomSceneID = modified?.id
        previewedCustom = modified
        if let modified {
            prefs.energy = modified.energy
            engine.setEnergy(modified.energy)
            showSettings.masters.merge(modified.masters) { $1 }
            engine.setShowSettings(showSettings)
            defaults.set(modified.id.uuidString, forKey: DefaultsKey.customScene)
        } else {
            defaults.removeObject(forKey: DefaultsKey.customScene)
        }
        prefs.scene = slot
        engine.setBuildDropGesture(held, look: modified)
        startLaserPad(LaserPad(bank: sceneBank, slot: slot))
        scheduleSave()
    }

    // MARK: Presets

    /// The draft the editor opens for a pad: the saved edit or factory look. An untouched House pad
    /// opens with the live Energy, speed and levels it plays with.
    public func presetDraft(_ slot: SceneID) -> CustomScene { presetLook(slot) ?? liveHouseDraft(slot) }

    /// The House factory scene of `slot` with the live controls the plain scene plays with.
    private func liveHouseDraft(_ slot: SceneID) -> CustomScene {
        var draft = HouseSceneBank.scene(for: slot)
        draft.energy = prefs.energy
        draft.subdivision = slot == .aurora || slot == .respiro ? .one : prefs.subdivision
        draft.masters = showSettings.masters
        return draft.sanitized
    }

    /// A personal (House) copy of a pad's look, with a new id.
    public func presetCopyDraft(_ slot: SceneID) -> CustomScene {
        var draft = presetScene(slot)
        draft.id = UUID()
        draft.presetSlot = nil
        draft.presetBank = .house
        draft.name += String(localized: " (copy)")
        return draft
    }

    /// The ready-made variants of a pad of the bank on screen (`EDMVariants`): only the EDM bank
    /// itself has any.
    public func variants(for slot: SceneID) -> [CustomScene] {
        sceneBank == .club ? EDMVariants.variants(for: pad(for: slot)) : []
    }

    /// Puts a ready-made variant on its pad of the EDM bank, as that pad's saved scene: the same as
    /// editing the pad into it and saving. If the pad is playing, the variant takes over without a new
    /// start; if the show is stopped on that pad, the variant is what Play brings back, and nothing
    /// starts here; otherwise it plays the next time the pad does, by hand or by Auto, which stays as
    /// it is. Nothing happens in another bank, with a scene that is not a variant, or while the editor
    /// is open.
    public func useVariant(_ variant: CustomScene) {
        guard editorBackup == nil, sceneBank == .club, let slot = variant.presetSlot,
            let scene = EDMVariants.scene(id: variant.id), scene.presetSlot == slot
        else { return }
        // The pads of the EDM bank always play a look, the factory's or a saved one, under an id no
        // other bank shares: this pad is the one the show is on when that look is the active one.
        let current = activeCustomSceneID != nil && activeCustomSceneID == presetLook(slot)?.id
        let saved = presets.upsert(scene)
        guard current else { return }
        // `showHeld` is the session's own record of Stop, Pause and the hold at launch, and every
        // way to stop the engine goes through it. The engine's snapshot says the same only a frame
        // later: right after Stop it still reads as playing, and applying the look then would start
        // the show again; right after Play it still reads as stopped, and the look must reach the
        // start that is on its way.
        guard showHeld else {
            applyCustomScene(saved)
            return
        }
        // Stopped on this pad: the show stays stopped, and Play brings back the look chosen now
        // instead of the one that was playing at the stop.
        previewedCustom = saved
        activeCustomSceneID = saved.id
        defaults.set(saved.id.uuidString, forKey: DefaultsKey.customScene)
        scheduleSave()
    }

    /// Deletes the bank's edit of a pad. If it was playing, the plain pad takes over. If the show is
    /// stopped on it, the show stays stopped and Play brings back the plain pad.
    public func resetPreset(_ slot: SceneID) {
        guard let saved = presets.preset(pad(for: slot), bank: sceneBank) else { return }
        presets.delete(id: saved.id)
        guard activeCustomSceneID == saved.id else { return }
        // `showHeld`, not the snapshot: see `useVariant`.
        guard showHeld else {
            startPad(slot)
            return
        }
        // The pad's look now that the edit is gone: the factory's, or none for a plain House pad.
        let original = presetLook(slot)
        previewedCustom = original
        activeCustomSceneID = original?.id
        prefs.scene = pad(for: slot)
        if let original {
            defaults.set(original.id.uuidString, forKey: DefaultsKey.customScene)
        } else {
            defaults.removeObject(forKey: DefaultsKey.customScene)
        }
        scheduleSave()
    }

    public func deleteCustomScene(_ scene: CustomScene) {
        presets.delete(id: scene.id)
        if activeCustomSceneID == scene.id { startPad(scene.base) }
    }

    // MARK: Scene editor

    public var isEditing: Bool { editorBackup != nil }

    /// The draft for "edit the running scene": its look, or the House preset of the plain scene playing.
    public func runningSceneDraft() -> CustomScene {
        let playing = snapshot
        if let look = playing.sceneLook ?? (playing.stopped ? previewedCustom : nil) { return look }
        // A plain playing scene is a House preset, even while the user browses another bank.
        if let edit = presets.preset(playing.scene, bank: .house) { return edit }
        var draft = liveHouseDraft(playing.scene)
        draft.subdivision = prefs.subdivision
        return draft
    }

    // MARK: Banks

    /// Adds a bank whose pads start from `origin`'s scenes and shows it. nil when no more banks fit.
    @discardableResult
    public func addSceneBank(name: String, origin: SceneBank) -> SceneBankInfo? {
        guard let bank = presets.addSceneBank(name: name, origin: origin) else { return nil }
        setSceneBank(bank.id)
        return bank
    }

    public func renameSceneBank(_ id: SceneBank, to name: String) {
        presets.renameSceneBank(id, to: name)
        onChange?()
    }

    /// Removes a user bank and its pad edits. A scene of that bank that is playing keeps playing;
    /// if the bank was shown, its origin is shown instead.
    public func deleteSceneBank(_ id: SceneBank) {
        guard let bank = presets.sceneBanks.first(where: { $0.id == id }), !id.isBuiltIn else { return }
        presets.deleteSceneBank(id)
        if sceneBank == id { setSceneBank(bank.origin) }
    }

    /// Checkpoints the show so Cancel (or quitting) restores it exactly. False if already editing.
    @discardableResult
    public func beginEditing() -> Bool {
        guard editorBackup == nil else { return false }
        editorBackup = EditorBackup(
            scene: prefs.scene, energy: prefs.energy, subdivision: prefs.subdivision, show: showSettings,
            custom: previewedCustom, laserPad: laserPad)
        engine.beginScenePreview()
        return true
    }

    /// Live preview of an editor draft. Nothing is persisted.
    public func previewCustomScene(_ draft: CustomScene) {
        guard editorBackup != nil else { return }
        applyCustomScene(draft, persist: false)
    }

    /// Saves the draft and keeps it playing. False if the editor was not open.
    @discardableResult
    public func finishEditing(_ draft: CustomScene) -> Bool {
        guard editorBackup != nil else { return false }
        let saved = presets.upsert(draft)
        editorBackup = nil
        engine.finishScenePreview(restore: false)
        applyCustomScene(saved)
        return true
    }

    /// Restores the checkpoint taken by `beginEditing`. False if the editor was not open.
    @discardableResult
    public func cancelEditing() -> Bool {
        guard let before = editorBackup else { return false }
        editorBackup = nil
        prefs.scene = before.scene
        prefs.energy = before.energy
        prefs.subdivision = before.subdivision
        showSettings = before.show
        previewedCustom = before.custom
        activeCustomSceneID = before.custom?.id
        engine.finishScenePreview(restore: true)
        startLaserPad(before.laserPad)
        onResetTakeover?(nil)
        scheduleSave()
        return true
    }

    // MARK: Levels

    public func setMaster(_ v: Double) {
        if !handlingMIDI { onResetTakeover?(.master) }
        prefs.master = v
        engine.setMaster(v)
        scheduleSave()
    }

    public func setEnergy(_ v: Double) {
        if !handlingMIDI { onResetTakeover?(.energy) }
        prefs.energy = v
        engine.setEnergy(v)
        scheduleSave()
    }

    public func setLevel(_ role: FixtureRole, _ value: Double) {
        if !handlingMIDI { onResetTakeover?(Self.takeoverAction(for: role)) }
        showSettings.setLevel(role, value)
        engine.setLevel(role, value)
        scheduleSave()
    }

    /// Master of any rig group. The classic groups go through `setLevel(_:_:)` (their own MIDI
    /// takeover); another group updates the show levels and the engine.
    public func setLevel(group id: RigGroupID, _ value: Double) {
        if let role = FixtureRole(groupID: id) { return setLevel(role, value) }
        showSettings.setLevel(group: id, value)
        engine.setShowSettings(showSettings)
        scheduleSave()
    }

    public func setWhiteLevel(_ value: Double) {
        showSettings.whiteLevel = value.isFinite ? min(1, max(0, value)) : 0
        engine.setWhiteLevel(showSettings.whiteLevel)
        scheduleSave()
    }

    public func setAccentLevel(_ value: Double) {
        if !handlingMIDI { onResetTakeover?(.accentLevel) }
        showSettings.accentLevel = value
        engine.setAccentLevel(value)
        scheduleSave()
    }

    public func setSubdivision(_ s: Subdivision) {
        guard !snapshot.movementLocked else { return }
        prefs.subdivision = s
        engine.setSubdivision(s, immediate: false)
        scheduleSave()
    }

    static func takeoverAction(for role: FixtureRole) -> ControlAction {
        switch role {
        case .left: return .levelLeft
        case .center: return .levelCenter
        case .right: return .levelRight
        }
    }

    /// The on-screen value of a continuous control, for soft takeover and controller feedback.
    public func controlValue(_ action: ControlAction) -> Double {
        if let role = action.role { return showSettings.level(role) }
        switch action {
        case .master: return prefs.master
        case .energy: return prefs.energy
        case .accentLevel: return showSettings.accentLevel
        default: return 0
        }
    }

    // MARK: Blackout, output, transport

    public func blackoutOn() {
        prefs.blackout = true
        engine.setBlackout(true)
        savePreferencesNow()
    }

    public func toggleBlackout() {
        prefs.blackout = !snapshot.blackout
        engine.setBlackout(prefs.blackout)
        savePreferencesNow()
    }

    public func toggleOutput() {
        prefs.outputEnabled = !(snapshot.outputRequested || snapshot.armed)
        engine.setOutputRequested(prefs.outputEnabled)
        savePreferencesNow()
    }

    public func setStartStopSync(_ on: Bool) {
        prefs.startStopSync = on
        engine.setStartStopSync(on)
        scheduleSave()
    }

    /// Preferences that only the app's services act on (beat source, deck): changed and saved later.
    public func updatePreferences(_ change: (inout Preferences) -> Void) {
        change(&prefs)
        scheduleSave()
    }

    // MARK: Output target

    /// Node selection and manual IP belong to Art-Net; other drivers keep their own settings.
    private func applyArtNetSelection(_ p: Preferences) {
        guard p.output.driverID == OutputDriverRegistry.defaultDriverID else { return }
        if let ip = p.manualIP.flatMap(IPv4Address.init(string:)) {
            engine.setManualIP(ip)
        } else {
            engine.setPreferredIdentity(p.preferredNodeIdentity)
        }
    }

    /// Changes the output driver or its settings. Output is switched off first.
    public func setOutput(_ settings: OutputSettings) {
        var s = settings
        if s.driverID == SACNDriver.driverID, s.sacn.cid == nil { s.sacn.cid = UUID() }
        guard s != prefs.output else { return }
        prefs.output = s
        prefs.outputEnabled = false
        engine.useOutputDriver(s.driverID, registry: s.registry)
        applyArtNetSelection(prefs)
        scheduleSave()
    }

    public func selectNode(_ id: String?) {
        prefs.outputEnabled = false
        prefs.preferredNodeIdentity = id
        prefs.manualIP = nil
        engine.setManualIP(nil)
        engine.selectNode(id)
        scheduleSave()
    }

    /// Returns an error message for invalid input.
    public func useManualIP(_ text: String) -> String? {
        guard let ip = IPv4Address(string: text), !ip.isUnspecified, !ip.isLoopback, ip.octets[3] != 255 else {
            return String(localized: "Invalid IPv4 address.")
        }
        prefs.manualIP = ip.description
        prefs.outputEnabled = false
        prefs.preferredNodeIdentity = nil
        engine.setManualIP(ip)
        scheduleSave()
        return nil
    }

    public func clearManualIP() {
        prefs.outputEnabled = false
        prefs.manualIP = nil
        engine.setManualIP(nil)
        scheduleSave()
    }

    /// The engine picked a node by itself: remember it for the next launch.
    public func rememberAutoSelectedNode(_ id: String?) {
        prefs.preferredNodeIdentity = id
        scheduleSave()
    }

    /// A new patch was saved: output stays off until the user enables it again.
    public func patchDidChange() {
        prefs.outputEnabled = false
        savePreferencesNow()
    }

    // MARK: Laser

    /// The look the laser plays now: the one assigned to `laserPad`, or the default look.
    public var laserLook: LaserLook? { laserSettings.look(for: laserPad) }

    /// The pad a scene belongs to for the laser: its bank and slot, nil for a personal scene.
    static func laserPad(of scene: CustomScene) -> LaserPad? {
        scene.presetSlot.map { LaserPad(bank: scene.presetBank, slot: $0) }
    }

    /// A pad starts (nil: a personal scene): its laser look goes to the engine, which switches when the
    /// pad's scene starts on the grid.
    private func startLaserPad(_ pad: LaserPad?) {
        laserPad = pad
        applyLaserLook()
    }

    /// Sends the current look to the engine when it differs from the one last sent.
    private func applyLaserLook() {
        let look = laserLook
        guard !laserLookSent || look != sentLaserLook else { return }
        laserLookSent = true
        sentLaserLook = look
        engine.setLaserLook(look)
    }

    /// The settings changed: the running pad follows at once, the file is written after the debounce.
    private func laserSettingsDidChange() {
        laserDirty = true
        applyLaserLook()
        scheduleSave()
    }

    /// Replaces looks, assignments and default look (sanitized, see `LaserSettings`).
    public func setLaserSettings(_ settings: LaserSettings) {
        let clean = settings.sanitized
        guard clean != laserSettings else { return }
        laserSettings = clean
        laserSettingsDidChange()
    }

    /// Gives a pad its look; nil removes the assignment, so the pad plays the default look. A look that
    /// does not exist is ignored. A slot `bank` does not show names the pad that stands in for it.
    public func assignLaserLook(_ id: UUID?, toBank bank: SceneBank, slot: SceneID) {
        let info = presets.sceneBanks.first { $0.id == bank }
        var next = laserSettings
        next.assign(id, bank: bank, slot: info?.pad(for: slot) ?? slot)
        setLaserSettings(next)
    }

    /// Saves a new look or replaces the one with the same id; a look that is playing changes live.
    /// Returns the stored copy.
    @discardableResult
    public func upsertLaserLook(_ look: LaserLook) -> LaserLook {
        var next = laserSettings
        let stored = next.upsert(look)
        setLaserSettings(next)
        return stored
    }

    /// Deletes a look and its assignments; pads that used it play the default look. Deleting the
    /// default look makes the first remaining look the default. False for an unknown look and for the
    /// last look, which cannot be deleted.
    @discardableResult
    public func deleteLaserLook(_ id: UUID) -> Bool {
        var next = laserSettings
        guard next.delete(id) else { return false }
        setLaserSettings(next)
        return true
    }

    /// Makes an existing look the one every pad without an assignment plays.
    public func setDefaultLaserLook(_ id: UUID) {
        var next = laserSettings
        guard next.setDefault(id) else { return }
        setLaserSettings(next)
    }

    // MARK: Auto scenes

    /// Auto on: the music picks the scene, starting at once with the pad of the level it is at now
    /// (as soon as music is heard, if there is none yet). Auto off: the scene that plays stays.
    /// A scene pad, a personal scene, Stop and Build → Drop turn it off by themselves.
    public func setAutoScenes(_ on: Bool) {
        guard on != prefs.autoScenes else { return }
        guard on else {
            endAutoScenes()
            scheduleSave()
            return
        }
        prefs.autoScenes = true
        autoWaiting = true
        scheduleSave()
        // Like a pad press, switching Auto on starts a show that is stopped.
        if autoHearing, editorBackup == nil { startAutoPad() }
    }

    /// The pad of the selected bank each level plays. The pad of the level that is playing changes at once.
    public func setAutoScenePads(_ pads: AutoScenePads) {
        guard pads != prefs.autoScenePads else { return }
        let changesNow = pads[autoLevel] != prefs.autoScenePads[autoLevel]
        prefs.autoScenePads = pads
        scheduleSave()
        guard prefs.autoScenes, changesNow else { return }
        autoWaiting = true
        startAutoPadIfPossible()
    }

    /// Where "Build" and "Drop" begin. Nothing starts by itself: the next reports of the music are
    /// judged with the new values.
    public func setAutoThresholds(_ thresholds: AutoThresholds) {
        guard thresholds != prefs.autoThresholds else { return }
        prefs.autoThresholds = thresholds
        auto.thresholds = thresholds
        scheduleSave()
    }

    /// The music as the Listen beat source hears it, about thirty times a second and once when it stops.
    /// - Parameters:
    ///   - sound: the true loudness, the bass and whether anything plays.
    ///   - beat: beat position of the timeline, for the holds.
    ///   - active: Listen is the beat source and hears sound. Without that, and while `sound` is
    ///     silent, the level stays and Auto leaves the scene alone.
    public func feedAutoScenes(sound: SoundReading, beat: Double, active: Bool) {
        let wasHearing = autoHearing
        autoHearing = active && !sound.silent
        // Music that was not being followed (first heard, or Auto still waiting for it) is judged
        // afresh. After a silence while Auto follows, the level stays and its holds start again.
        let following = prefs.autoScenes && !autoWaiting
        if autoHearing, !wasHearing, !following { auto.reset(to: sound) }
        let decided = auto.update(sound: sound, beat: beat, active: active)
        autoLevel = auto.level
        guard prefs.autoScenes else { return }
        if decided != nil { autoWaiting = true }
        startAutoPadIfPossible()
    }

    /// The part of the track from a source that knows it (rekordbox): no thresholds and no holds.
    /// Fed about thirty times a second: a report that changes nothing publishes and starts nothing.
    /// - Parameters:
    ///   - level: the level to play; nil leaves the level as it is.
    ///   - active: the source follows a track. Without that Auto leaves the scene alone.
    public func feedAutoLevel(_ level: AutoLevel?, active: Bool) {
        autoHearing = active
        if let level, level != autoLevel {
            _ = auto.take(level: level)
            autoLevel = level
            if prefs.autoScenes { autoWaiting = true }
        }
        guard prefs.autoScenes else { return }
        startAutoPadIfPossible()
    }

    /// Starts the pad Auto is waiting to start, unless the editor is open, the show is stopped or
    /// paused, or no music is heard.
    private func startAutoPadIfPossible() {
        guard autoWaiting, autoHearing, editorBackup == nil, !showHeld, !snapshot.stopped else { return }
        startAutoPad()
    }

    /// Starts the pad of the current level in the selected bank, through the path of a pad press.
    /// A pad that is already the one playing is not started again.
    private func startAutoPad() {
        autoWaiting = false
        let slot = pad(for: prefs.autoScenePads[autoLevel])
        let dark = showHeld || snapshot.stopped
        if !dark, laserPad == LaserPad(bank: sceneBank, slot: slot) { return }
        startPad(slot)
    }

    /// The user took over (or switched Auto off): the scene that plays stays.
    private func endAutoScenes() {
        autoWaiting = false
        if prefs.autoScenes { prefs.autoScenes = false }
    }

    // MARK: Bluetooth light

    /// The Bluetooth light as chosen in Setup: on or off, the controller and the mirrored light. The
    /// app's Bluetooth service acts on it; here it is only kept and saved.
    public func setBluetoothLight(_ settings: BluetoothLightSettings) {
        guard settings != prefs.bluetoothLight else { return }
        prefs.bluetoothLight = settings
        scheduleSave()
    }

    // MARK: MIDI

    /// Runs a controller command. Values it sets are not "moved on screen", so they keep soft takeover.
    public func perform(_ command: MIDICommand) {
        // Performance navigation cannot replace the live preview behind an unsaved editor.
        if editorBackup != nil {
            switch command {
            case .scene, .bank, .sceneFirstBeat, .cancelPending, .buildHold(true): return
            default: break
            }
        }
        handlingMIDI = true
        defer { handlingMIDI = false }
        switch command {
        case let .scene(s): selectScene(s)
        case let .master(v): setMaster(v)
        case let .energy(v): setEnergy(v)
        case let .level(group, value): setLevel(group: group, value)
        case let .accentLevel(value): setAccentLevel(value)
        case let .accent(on): engine.setAccent(on)
        case let .buildHold(on): setBuildDropHeld(on)
        case let .rate(rate): setSubdivision(rate)
        case .stop: stopShow()
        case .toggleBlackout: toggleBlackout()
        case .toggleOutput: toggleOutput()
        case let .bank(bank): setSceneBank(bank)
        case .sceneFirstBeat: onSceneFirstBeat?()
        case .cancelPending: cancelPendingLaunch()
        case .toggleAutoScenes: setAutoScenes(!prefs.autoScenes)
        }
    }

    // MARK: Persistence

    private func scheduleSave() {
        saveScheduler.schedule { [weak self] in self?.savePreferencesNow() }
    }

    /// Writes preferences and show levels. While the editor is open the checkpoint is saved, never the draft.
    public func savePreferencesNow() {
        var savedPrefs = prefs
        var savedShow = showSettings
        if let before = editorBackup {
            savedPrefs.scene = before.scene
            savedPrefs.energy = before.energy
            savedPrefs.subdivision = before.subdivision
            savedShow = before.show
        }
        do {
            try store.savePreferences(savedPrefs)
            try store.saveShowSettings(savedShow)
        } catch {
            storageErrors.append(Self.preferencesSaveError(error))
        }
        saveLaserSettingsIfChanged()
    }

    /// Writes `laser.json` when the looks or assignments changed since the last write. Part of every
    /// preferences save, because a later scheduled save replaces the one still pending.
    private func saveLaserSettingsIfChanged() {
        guard laserDirty else { return }
        do {
            try store.saveLaserSettings(laserSettings)
            laserDirty = false
        } catch {
            storageErrors.append(String(localized: "Could not save the laser looks: \(String(describing: error.localizedDescription))"))
        }
    }

    /// Writes the MIDI map (learned mappings); a failure is shown with the other storage errors.
    public func saveMIDIMap(_ map: MIDIMap) {
        do { try store.saveMIDIMap(map) } catch {
            storageErrors.append(String(localized: "Could not save the MIDI map: \(String(describing: error.localizedDescription))"))
        }
    }

    /// Adds a message to the storage errors shown in Setup.
    public func reportStorageError(_ message: String) {
        storageErrors.append(message)
    }

    static func preferencesSaveError(_ error: Error) -> String {
        String(localized: "Could not save preferences: \(String(describing: error.localizedDescription))")
    }
}
