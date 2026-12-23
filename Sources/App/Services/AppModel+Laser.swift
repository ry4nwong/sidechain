import AppKit
import Combine
import SidechainCore
import SidechainEngine

// MARK: Laser

/// The laser for the UI: the patched laser, the looks and their pads, and the bench. Looks and
/// assignments live in the session (`laser.json`); `AppModel.publishSession` republishes them as
/// `laserSettings` and `laserPad`.
extension AppModel {
    /// The first patched fixture whose profile has control channels (a laser), with that profile.
    var patchedLaser: (fixture: PatchedFixture, profile: FixtureProfile)? {
        let profiles = patch.library(base: library)
        for fixture in patch.fixtures {
            if let profile = profiles.profile(id: fixture.profileID), profile.hasControls { return (fixture, profile) }
        }
        return nil
    }

    /// The profile the bench edits looks for: the patched laser's, otherwise the first laser profile of
    /// the library, so looks can be prepared before a laser is patched.
    var laserBenchProfile: FixtureProfile? {
        patchedLaser?.profile ?? library.profiles.first { $0.hasControls && $0.laser != nil }
    }

    /// The look the laser plays now: the one of the running pad, or the default look.
    var laserLook: LaserLook? { laserSettings.look(for: laserPad) }

    /// "Drop · EDM": the pad's name as its card shows it, and its bank.
    func laserPadTitle(_ pad: LaserPad) -> String {
        let bank = customScenes.sceneBanks.first { $0.id == pad.bank } ?? .house
        let name = customScenes.preset(pad.slot, bank: pad.bank)?.name ?? FactoryScenes.scene(for: pad.slot, in: bank).name
        return "\(name) · \(bank.name)"
    }

    /// Gives a pad its look; nil removes the assignment, so the pad plays the default look.
    func assignLaserLook(_ id: UUID?, to pad: LaserPad) { session.assignLaserLook(id, toBank: pad.bank, slot: pad.slot) }

    /// The look of every pad without one of its own, and of personal scenes.
    func setDefaultLaserLook(_ id: UUID) { session.setDefaultLaserLook(id) }

    /// When a saved look lets the laser light up.
    func setLaserGate(_ gate: LaserGate, look id: UUID) {
        guard var look = laserSettings.look(id: id), look.gate != gate else { return }
        look.gate = gate
        session.upsertLaserLook(look)
    }

    /// Saves a new look or replaces the one with the same id; a look that is playing changes at once.
    @discardableResult
    func saveLaserLook(_ look: LaserLook) -> LaserLook { session.upsertLaserLook(look) }

    /// False for the last look, which cannot be deleted.
    @discardableResult
    func deleteLaserLook(_ id: UUID) -> Bool { session.deleteLaserLook(id) }

    /// The user's names for what the channels of the bench's laser show; empty without a laser profile.
    var laserNames: LaserNames { laserBenchProfile.map { laserSettings.names(profile: $0.id) } ?? LaserNames() }

    /// Saves the names for the bench's laser (in the laser settings file).
    func setLaserNames(_ names: LaserNames) {
        guard let profile = laserBenchProfile else { return }
        var next = laserSettings
        next.setNames(names, profile: profile.id)
        session.setLaserSettings(next)
    }

    /// Bench bytes replace the look for every patched laser while set; nil returns to the look.
    /// Blackout and master 0 still win in the engine.
    func setLaserBench(_ bytes: [UInt8]?) { engine.setLaserBench(bytes) }

    /// Called by "Open bench" before the window opens: the bench starts from the look that is playing
    /// (unless it holds unsaved edits) and goes live when its window appears.
    func prepareLaserBench() { laserBench.requestOpen(in: self) }

    /// App shutdown: the bench stops and its bytes are cleared.
    func closeLaserBench() {
        laserBench.shutDown()
        engine.setLaserBench(nil)
    }
}

// MARK: - Bench model

/// The values the bench sends this moment, for the small "now" labels of its rows. Published only when
/// a byte changes, so the rows are not redrawn at the timer's rate.
@MainActor
final class LaserBenchNow: ObservableObject {
    @Published private(set) var bytes: [UInt8] = []

    func update(_ next: [UInt8]) {
        if next != bytes { bytes = next }
    }
}

/// The laser bench: the look being edited (a copy; nothing is saved until Update or Save as new) and
/// the Live switch that sends it to the engine.
///
/// While the bench window is open a 30 Hz timer on the main run loop renders the draft for the current
/// beat and Energy. With Live on, the bytes go to `LightEngine.setLaserBench` whenever they change. The
/// bench is cleared when Live goes off, when the window closes (`windowClosed`, also noticed by the
/// timer if no close event arrived) and at shutdown.
@MainActor
final class LaserBenchModel: ObservableObject {
    /// The look on the bench.
    @Published var draft = LaserLook(name: "", gate: .followScene) {
        didSet { if draft != oldValue { render() } }
    }
    /// The saved look the draft was copied from; nil before the first look is loaded.
    @Published private(set) var sourceID: UUID?
    /// Send the draft to the laser while the window is open.
    @Published var live = false {
        didSet { if live != oldValue { liveChanged() } }
    }
    @Published private(set) var isOpen = false
    let now = LaserBenchNow()

    /// The channel (1-based) the Explore strip steps through; nil until one is chosen (the strip then
    /// takes the pattern of the first layer).
    @Published var exploring: Int?
    /// The bench is walking through the values of `exploring` by itself.
    @Published private(set) var walking = false
    /// How far one step of the walk goes, and how long each value stays (`LaserWalk`).
    @Published var walkStep = 1
    @Published var walkSeconds = 2.0
    /// When the walk takes its next step.
    private var nextWalk = Date.distantFuture

    /// The saved look as it was when the draft was loaded: the draft has unsaved edits when it differs.
    private var baseline: LaserLook?
    private weak var app: AppModel?
    private weak var window: NSWindow?
    /// The window has been on screen since it was attached (it is attached before it is shown).
    private var windowWasVisible = false
    private var closeObserver: NSObjectProtocol?
    /// Watches the arrow keys while the bench window is open (`handleKey`).
    private var keyMonitor: Any?
    private var timer: Timer?
    private var lastSent: [UInt8]?
    /// "Open bench" was pressed: the window goes live when it appears. A window that appears any other
    /// way (macOS reopening it at launch, the Window menu) starts with Live off, so the laser never
    /// lights up without the user asking for it.
    private var liveOnOpen = false

    var hasUnsavedChanges: Bool { draft != baseline }

    // MARK: Window

    func requestOpen(in app: AppModel) {
        self.app = app
        if !isOpen { liveOnOpen = true }
        syncWithSaved()
    }

    func windowAppeared(in app: AppModel) {
        self.app = app
        isOpen = true
        watchKeys()
        syncWithSaved()
        startTimer()
        live = liveOnOpen
        liveOnOpen = false
        render()
    }

    /// The bench window, to notice when it closes and to keep macOS from reopening it at the next launch.
    func attach(_ window: NSWindow?) {
        guard window !== self.window else { return }
        if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) }
        closeObserver = nil
        self.window = window
        windowWasVisible = false
        guard let window else { return }
        window.isRestorable = false
        closeObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) {
            [weak self] _ in
            MainActor.assumeIsolated { self?.windowClosed() }
        }
    }

    func windowClosed() {
        guard isOpen || live || timer != nil else { return }
        walking = false
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        isOpen = false
        liveOnOpen = false
        timer?.invalidate()
        timer = nil
        if live { live = false } else { clearEngine() }
    }

    func shutDown() {
        windowClosed()
        if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) }
        closeObserver = nil
    }

    // MARK: Looks

    /// Starts from the look that is playing, or follows a saved look that changed elsewhere, unless the
    /// draft holds unsaved edits.
    func syncWithSaved() {
        guard let app else { return }
        if sourceID == nil || baseline == nil {
            if let look = app.laserLook { load(look) }
            return
        }
        guard !hasUnsavedChanges else { return }
        if !isOpen, let playing = app.laserLook {
            load(playing)
        } else if let id = sourceID, let saved = app.laserSettings.look(id: id) {
            if saved != baseline { load(saved) }
        } else if let fallback = app.laserLook {
            load(fallback)
        }
    }

    func load(_ look: LaserLook) {
        baseline = look
        sourceID = look.id
        draft = look
    }

    func pick(_ id: UUID) {
        guard let look = app?.laserSettings.look(id: id) else { return }
        load(look)
    }

    func set(_ setting: ControlSetting, channel: Int, profile: FixtureProfile) {
        var next = draft
        next.set(setting, channel: channel, profile: profile)
        if next != draft { draft = next }
    }

    // MARK: Exploring

    /// ← and → step the explored control by one value, with Shift by ten: only in the bench window,
    /// and not while a text box is being typed in, where the arrows move the cursor.
    private func watchKeys() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            // Plain values out of the event before the hop: an event is not to be passed around.
            let keyCode = event.keyCode, flags = event.modifierFlags.rawValue, windowNumber = event.windowNumber
            let taken = MainActor.assumeIsolated { self?.handleKey(keyCode: keyCode, flags: flags, windowNumber: windowNumber) == true }
            return taken ? nil : event
        }
    }

    /// True when the key was an arrow for the bench, which then takes it.
    private func handleKey(keyCode: UInt16, flags: UInt, windowNumber: Int) -> Bool {
        guard let window, window.windowNumber == windowNumber, window.isKeyWindow, !(window.firstResponder is NSText) else { return false }
        let modifiers = NSEvent.ModifierFlags(rawValue: flags)
        guard modifiers.intersection([.command, .option, .control]).isEmpty,
            let direction = LaserBenchModel.arrowDirection(keyCode: keyCode), let profile = app?.laserBenchProfile
        else { return false }
        stopWalk()
        nudge(direction, fine: modifiers.contains(.shift), profile: profile)
        return true
    }

    /// −1 for the left arrow, +1 for the right one, nil for any other key.
    nonisolated static func arrowDirection(keyCode: UInt16) -> Int? {
        switch keyCode {
        case 123: return -1
        case 124: return 1
        default: return nil
        }
    }

    /// The channel the Explore strip works on: the one chosen, else the pattern of the first layer,
    /// else the first control channel.
    func exploredChannel(profile: FixtureProfile) -> Int? {
        if let exploring, profile.channel(exploring)?.kind == .control { return exploring }
        if let pattern = profile.laser?.layers.first?.pattern, profile.channel(pattern)?.kind == .control { return pattern }
        return profile.channels.indices.map { $0 + 1 }.first { profile.channel($0)?.kind == .control }
    }

    /// What a channel sends this moment: its fixed value, or the byte last rendered for one that moves.
    func value(channel: Int, profile: FixtureProfile) -> UInt8 {
        if case .fixed(let value) = draft.setting(channel: channel, profile: profile) { return value }
        let index = channel - 1
        return index >= 0 && index < now.bytes.count ? now.bytes[index] : (profile.channel(channel)?.value ?? 0)
    }

    /// Holds the explored channel at `value`, or at the last value that means something when `value`
    /// is past it (a number typed for a library with fewer patterns). A channel that was stepping or
    /// following Energy becomes fixed: the point is that the laser stands still on one value.
    func hold(_ value: UInt8, profile: FixtureProfile) {
        guard let channel = exploredChannel(profile: profile) else { return }
        set(.fixed(min(value, context(channel: channel, profile: profile).lastValue)), channel: channel, profile: profile)
    }

    /// What a channel's values mean now: for a pattern channel, the library its group channel has chosen.
    func context(channel: Int, profile: FixtureProfile) -> LaserContext {
        profile.laserContext(channel: channel) { value(channel: $0, profile: profile) }
    }

    /// One step along the explored channel (negative: back), stopping at 0 and at the last value that
    /// means something (255, or the last pattern of the library).
    func step(_ steps: Int, profile: FixtureProfile) {
        guard let channel = exploredChannel(profile: profile) else { return }
        let last = context(channel: channel, profile: profile).lastValue
        hold(min(last, LaserWalk.value(value(channel: channel, profile: profile), movedBy: steps)), profile: profile)
    }

    /// A press of ◀ or ▶, or of an arrow key. On a control with names it goes to where the next name
    /// starts, so named pictures are walked one picture at a time; `fine` (Shift) then moves a single
    /// value. On a control without names it moves one value, and ten with `fine`.
    func nudge(_ direction: Int, fine: Bool, profile: FixtureProfile) {
        guard let app, let channel = exploredChannel(profile: profile) else { return }
        let scope = context(channel: channel, profile: profile).scope
        let names = app.laserNames
        if names.entries(channel: channel, scope: scope).isEmpty {
            step(direction * (fine ? 10 : 1), profile: profile)
        } else if fine {
            step(direction, profile: profile)
        } else if let next = names.neighbour(
            of: value(channel: channel, profile: profile), channel: channel, scope: scope, direction: direction)
        {
            hold(next, profile: profile)
        }
    }

    /// Starts or pauses the walk. It starts by standing on the current value for one interval.
    func toggleWalk() {
        walking.toggle()
        nextWalk = walking ? Date().addingTimeInterval(walkSeconds) : .distantFuture
    }

    func stopWalk() {
        walking = false
        nextWalk = .distantFuture
    }

    /// The walk's part of the timer: one step when its time has come, and the end at 255.
    private func walk(profile: FixtureProfile) {
        guard walking, Date() >= nextWalk, let channel = exploredChannel(profile: profile) else { return }
        let current = value(channel: channel, profile: profile)
        if LaserWalk.isAtEnd(current, step: walkStep) || current >= context(channel: channel, profile: profile).lastValue {
            stopWalk()
            return
        }
        // The next time first: the step changes the draft, which renders, which comes back here.
        nextWalk = Date().addingTimeInterval(walkSeconds)
        step(walkStep, profile: profile)
    }

    /// Names the band that starts at the explored channel's current value; an empty name removes the
    /// name of the band the value is in.
    func name(_ text: String, profile: FixtureProfile) {
        guard let app, let channel = exploredChannel(profile: profile) else { return }
        var names = app.laserNames
        let current = value(channel: channel, profile: profile)
        // A control that moves by itself is held on the value it has this moment, so the name is given
        // to what stays on the wall and not to a value that has already passed.
        if draft.setting(channel: channel, profile: profile).mode != .fixed { hold(current, profile: profile) }
        // A pattern's name belongs to the library it was seen in.
        let scope = context(channel: channel, profile: profile).scope
        if LaserNames.cleanName(text).isEmpty {
            names.removeName(channel: channel, value: current, scope: scope)
        } else {
            names.setName(text, channel: channel, value: current, scope: scope)
        }
        app.setLaserNames(names)
    }

    /// The saved look the draft came from still exists.
    var canUpdate: Bool { sourceID.flatMap { app?.laserSettings.look(id: $0) } != nil }

    func update() {
        guard let app, let id = sourceID, app.laserSettings.look(id: id) != nil else { return }
        var look = draft
        look.id = id
        load(app.saveLaserLook(look))
    }

    func saveAsNew() {
        guard let app else { return }
        var look = draft
        look.id = UUID()
        look.name = app.laserSettings.uniqueLookName(draft.name)
        load(app.saveLaserLook(look))
    }

    func delete() {
        guard let app, let id = sourceID, app.deleteLaserLook(id) else { return }
        if let next = app.laserLook ?? app.laserSettings.looks.first { load(next) }
    }

    // MARK: Output

    private func liveChanged() {
        lastSent = nil
        if live { render() } else { clearEngine() }
    }

    private func clearEngine() {
        lastSent = nil
        app?.setLaserBench(nil)
    }

    private func startTimer() {
        guard timer == nil else { return }
        // The rate the engine itself renders at: a slide looks on the bench as it will in the show.
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = 0.01
        // Common modes: the bench keeps following the beat while a slider is dragged.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func tick() {
        // A safety net: the window went away without a close event reaching `windowClosed`. A hidden
        // app and a window in the Dock still count as open.
        if let window, !NSApp.isHidden {
            if window.isVisible {
                windowWasVisible = true
            } else if windowWasVisible, !window.isMiniaturized {
                windowClosed()
                return
            }
        }
        render()
    }

    /// Renders the draft for this moment; with Live on, sends it when a byte changed.
    private func render() {
        guard let app, isOpen else { return }
        guard let profile = app.laserBenchProfile else {
            now.update([])
            return
        }
        walk(profile: profile)
        let snapshot = app.snapshot
        let bytes = draft.benchBytes(profile: profile, beat: snapshot.tempo.beat, energy: snapshot.energy)
        now.update(bytes)
        guard live, bytes != lastSent else { return }
        lastSent = bytes
        app.setLaserBench(bytes)
    }
}
