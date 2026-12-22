import Foundation
import RaysCore
import RaysEngine
import RaysTempo

// MARK: Auto scenes

/// Auto for the UI and the controllers: the music picks the scene. The state lives in the session
/// (`Preferences.autoScenes`, `autoScenePads`, `autoThresholds`); `AppModel.publishSession`
/// republishes it as `prefs` and `autoLevel`.
extension AppModel {
    /// Auto is on: the music picks the scene.
    var autoScenesOn: Bool { prefs.autoScenes }

    /// Auto on: the pad of the music's level starts at once. Auto off: the scene that plays stays.
    /// A scene pad, a personal scene, Stop and Build → Drop turn Auto off by themselves.
    func setAutoScenes(_ on: Bool) { session.setAutoScenes(on) }

    /// The pad of the selected bank that each level plays.
    func setAutoScenePads(_ pads: AutoScenePads) { session.setAutoScenePads(pads) }

    /// Where "Build" and "Drop" begin on the meter of the true loudness (`SoundReading.level`).
    func setAutoThresholds(_ thresholds: AutoThresholds) { session.setAutoThresholds(thresholds) }

    /// Pause: fades to dark like Stop, but leaves Auto as it is, so Play goes on with the music.
    func pauseShow() { session.pauseShow() }

    /// The beat source follows music that plays: Listen hears music (`AudioTapListener.hearsMusic`,
    /// a locked beat is not needed), or rekordbox's master deck plays a track whose bars are known
    /// (`RekordboxListener.isFollowing`). The only time the music pushes Energy, and what the Auto
    /// button shows as "following". No other source knows whether music plays.
    var autoScenesHearing: Bool {
        switch session.prefs.beatSource {
        case .audio: return audioTap.hearsMusic
        case .rekordbox: return rekordbox.isFollowing
        case .auto, .link, .xdj, .midiClock: return false
        }
    }

    /// How far the music pushes Energy now, 0…1 ("Energy boost"), and nothing while no music plays.
    /// Listen: nothing below "Build starts at", the chosen amount at "Drop starts at" and above.
    /// rekordbox: nothing in a breakdown, half the amount in a build, all of it in a drop.
    var musicEnergyBoost: Double {
        guard autoScenesHearing else { return 0 }
        let amount = session.prefs.audioEnergyAmount
        if session.prefs.beatSource == .rekordbox { return RekordboxWording.drive(rekordbox.part) * amount }
        return session.prefs.autoThresholds.drive(for: audioTap.sound.level) * amount
    }

    /// Passes the listener's report on to Auto (about thirty times a second, and once when listening stops).
    /// Listen only: `AppModel.listenUpdated` does not call it while rekordbox is the beat source.
    func feedAutoScenes() {
        let hearing = session.prefs.beatSource == .audio && audioTap.hearsMusic
        session.feedAutoScenes(sound: audioTap.sound, beat: session.snapshot.tempo.beat, active: hearing)
    }

    /// Passes the part of the track rekordbox plays on to Auto (about thirty times a second, and once
    /// when following stops). Auto takes the part while a track with a map is on the master deck,
    /// playing or not, so a paused deck still steps a Drop down to Breakdown (the follower hands out
    /// the stepped-down part) and otherwise keeps the scene. rekordbox only:
    /// `AppModel.rekordboxUpdated` does not call it while another beat source is chosen.
    func feedRekordboxAuto() {
        session.feedAutoLevel(rekordbox.part.map(RekordboxWording.level), active: rekordbox.hasTrack)
    }
}
