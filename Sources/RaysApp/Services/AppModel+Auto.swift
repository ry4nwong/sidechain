import Foundation
import RaysCore
import RaysEngine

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

    /// Listen is the beat source and hears sound that is not silence: the only time Auto judges the
    /// music and the music pushes Energy. A locked beat is not needed: the loudness is there before
    /// the tempo is, and through every part without a beat.
    var autoScenesHearing: Bool {
        session.prefs.beatSource == .audio && audioTap.hearsSound && !audioTap.sound.silent
    }

    /// How far the music pushes Energy now, 0…1 ("Music drives Energy"): nothing below "Build
    /// starts at", the chosen amount at "Drop starts at" and above, and nothing while no music is heard.
    var musicEnergyBoost: Double {
        guard autoScenesHearing else { return 0 }
        return session.prefs.autoThresholds.drive(for: audioTap.sound.level) * session.prefs.audioEnergyAmount
    }

    /// Passes the listener's report on to Auto (about ten times a second, and once when listening stops).
    func feedAutoScenes() {
        session.feedAutoScenes(sound: audioTap.sound, beat: session.snapshot.tempo.beat, active: autoScenesHearing)
    }
}
