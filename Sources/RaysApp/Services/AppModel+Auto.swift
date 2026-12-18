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

    /// Where "Medium" and "Drop" begin on the scale of the music's bass energy.
    func setAutoThresholds(_ thresholds: AutoThresholds) { session.setAutoThresholds(thresholds) }

    /// Pause: fades to dark like Stop, but leaves Auto as it is, so Play goes on with the music.
    func pauseShow() { session.pauseShow() }

    /// Listen has a locked beat and sound is arriving: the only time Auto judges the music.
    var autoScenesHearing: Bool {
        session.prefs.beatSource == .audio && audioTap.locked && audioTap.hearsSound
    }

    /// Passes the listener's report on to Auto (about ten times a second, and once when listening stops).
    func feedAutoScenes() {
        session.feedAutoScenes(energy: audioTap.energy, beat: session.snapshot.tempo.beat, active: autoScenesHearing)
    }
}
