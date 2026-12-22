import Foundation
import RaysCore
import RaysControl
import RaysEngine

/// The Stream Deck's view of the app: what its keys show and what they start.
/// `selectScene`, `setBuildDropHeld`, `setFirstBeat`, `play`, `pauseShow`, `stopShow`,
/// `toggleOutput`, `toggleBlackout` and `setAutoScenes` are the model's own actions, the same the
/// screen and the keyboard use: a pad pressed on the deck turns Auto off like a pad on screen.
extension AppModel: StreamDeckHost {
    var isEditingScene: Bool { session.isEditing }

    func setFlashHeld(_ held: Bool) { engine.setAccent(held) }

    /// The Bank key walks through the banks in the order the screen lists them.
    func selectNextSceneBank() {
        let banks = customScenes.sceneBanks.map(\.id)
        guard !banks.isEmpty else { return }
        let current = banks.firstIndex(of: sceneBank) ?? -1
        setSceneBank(banks[(current + 1) % banks.count])
    }

    /// The tempo the First-beat key shows: what Listen hears while it is the beat source, the
    /// master deck's tempo while rekordbox is followed, the show's tempo otherwise (also for a
    /// rekordbox that is paused or cannot be read: the lights keep the tempo they have).
    private var streamDeckTempo: Double? {
        switch prefs.beatSource {
        case .audio: return audioTap.bpm
        case .rekordbox: return (rekordbox.isFollowing ? rekordbox.bpm : nil) ?? snapshot.tempo.bpm
        case .auto, .link, .xdj, .midiClock: return snapshot.tempo.bpm
        }
    }

    /// Listen's lock, for the key that shows it. Listen only: rekordbox has no lock to show.
    private var streamDeckListen: StreamDeckShowState.Listen? {
        guard prefs.beatSource == .audio else { return nil }
        return audioTap.locked ? .locked : .searching
    }

    /// Auto as the top bar shows it: off, needing a source that follows the music (Listen or
    /// rekordbox), waiting for music, or following a level.
    private var streamDeckAuto: AutoScenesStatus {
        let followsMusic = prefs.beatSource == .audio || prefs.beatSource == .rekordbox
        return AutoScenesStatus(on: prefs.autoScenes, listening: followsMusic, hearing: autoScenesHearing, level: autoLevel)
    }

    var streamDeckState: StreamDeckShowState {
        let s = snapshot
        let slots = SceneID.allCases
        var state = StreamDeckShowState()
        state.pads = slots.map { slot in
            let scene = presetScene(slot)
            return StreamDeckShowState.Pad(title: scene.name, colors: scene.palette.map(StreamDeckColor.init))
        }
        state.stopped = s.stopped
        // A pad is lit for the scene that plays, not for the one that is queued, and only
        // while the bank on the keys is the bank that scene comes from.
        if !s.stopped, session.currentSceneIsInBank { state.playingPad = slots.firstIndex(of: s.scene) }
        if let pending = s.pendingScene, s.pendingSceneBank == sceneBank { state.queuedPad = slots.firstIndex(of: pending) }
        switch streamDeckAuto {
        case .off: state.auto = .off
        case .needsListen: state.auto = .needsListen
        case .waiting: state.auto = .waiting
        case let .following(level): state.auto = .following(level.label)
        }
        state.blackout = s.blackout
        state.lightsOn = s.outputRequested || s.armed
        state.flashing = s.accentActive
        state.bankName = sceneBankInfo.name
        state.tempoText = StreamDeckShowState.tempoText(bpm: streamDeckTempo)
        state.listen = streamDeckListen
        return state
    }

    /// Called on every engine frame, Listen or rekordbox report and session change. Without a deck it
    /// costs two comparisons; with one, a small value is compared and the keys are looked at
    /// again only when it differs.
    func updateStreamDeck() {
        streamDeck.configure(enabled: prefs.streamDeckEnabled, brightness: prefs.streamDeckBrightness, keys: prefs.streamDeckKeys)
        guard streamDeck.isConnected else { return }
        let s = snapshot
        streamDeck.stateMayHaveChanged(
            StreamDeckChangeKey(
                bank: sceneBank, scene: s.scene, playingBank: session.currentSceneBank, pendingScene: s.pendingScene,
                pendingBank: s.pendingSceneBank, stopped: s.stopped, blackout: s.blackout,
                lightsOn: s.outputRequested || s.armed, flashing: s.accentActive, auto: streamDeckAuto,
                tempoTenths: StreamDeckShowState.tempoTenths(bpm: streamDeckTempo), listen: streamDeckListen))
    }

    // MARK: Setup

    func setStreamDeckEnabled(_ on: Bool) {
        session.updatePreferences { $0.streamDeckEnabled = on }
        updateStreamDeck()
    }

    /// What each key of the deck does (`StreamDeckKeys`).
    func setStreamDeckKeys(_ keys: StreamDeckKeys) {
        session.updatePreferences { $0.streamDeckKeys = keys }
        updateStreamDeck()
    }

    /// Brightness of the keys in percent (10…100).
    func setStreamDeckBrightness(_ percent: Int) {
        session.updatePreferences { $0.streamDeckBrightness = percent }
        updateStreamDeck()
    }
}
