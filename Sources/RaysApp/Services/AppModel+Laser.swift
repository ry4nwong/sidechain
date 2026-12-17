import AppKit
import Combine
import RaysCore
import RaysEngine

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

    /// "Drop · Club 130–138": the pad's name as its card shows it, and its bank.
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
/// While the bench window is open a 20 Hz timer on the main run loop renders the draft for the current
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

    /// The saved look as it was when the draft was loaded: the draft has unsaved edits when it differs.
    private var baseline: LaserLook?
    private weak var app: AppModel?
    private weak var window: NSWindow?
    /// The window has been on screen since it was attached (it is attached before it is shown).
    private var windowWasVisible = false
    private var closeObserver: NSObjectProtocol?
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
        let timer = Timer(timeInterval: 1.0 / 20, repeats: true) { [weak self] _ in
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
        let snapshot = app.snapshot
        let bytes = draft.benchBytes(profile: profile, beat: snapshot.tempo.beat, energy: snapshot.energy)
        now.update(bytes)
        guard live, bytes != lastSent else { return }
        lastSent = bytes
        app.setLaserBench(bytes)
    }
}
