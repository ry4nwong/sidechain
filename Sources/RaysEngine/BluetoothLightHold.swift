import Foundation

/// Why the light mirrored over Bluetooth is dark although its controller is connected. The engine
/// sends it black in each of these cases (see `LightEngine.setMirror`); Setup says which one applies,
/// so "connected but dark" always comes with what to press.
public enum BluetoothLightHold: Equatable, Sendable, CaseIterable {
    /// No light of the patch is mirrored (no rope in it, none chosen).
    case noLight
    /// The patch is empty, has errors or is not confirmed: nothing is sent to any light.
    case lightsNotConfirmed
    /// Lights are off: the output is neither asked for nor on.
    case lightsOff
    case blackout
    /// The master fader is at zero.
    case masterAtZero
    /// No scene is playing (after launch, or after Stop).
    case stopped

    /// The first reason that applies, in the order the user has to deal with them; nil when the show
    /// reaches the light. `hasLight`: a patched light is mirrored
    /// (`BluetoothLightSettings.mirroredFixture` is not nil).
    public static func reason(hasLight: Bool, snapshot s: EngineSnapshot) -> BluetoothLightHold? {
        guard hasLight else { return .noLight }
        switch s.readiness {
        case .noPatch, .invalidPatch, .notConfirmed: return .lightsNotConfirmed
        // What is left concerns the DMX interface only: the mirror does not need one.
        case .ready, .socketUnavailable, .noDevice, .noMatchingUniverse: break
        }
        guard s.outputRequested || s.armed else { return .lightsOff }
        if s.blackout { return .blackout }
        if s.master <= 0 { return .masterAtZero }
        if s.stopped { return .stopped }
        return nil
    }
}
