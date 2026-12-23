import Foundation
import SidechainCore
import SidechainOutput
import SidechainEngine

// MARK: Bluetooth light

/// The Bluetooth light: one patched light mirrored to an LED controller over Bluetooth. The
/// settings live in the session (`Preferences.bluetoothLight`); `bluetoothLight` is the link to the
/// controller, and the engine hands it the mirrored light's colour on every frame.
extension AppModel {
    /// The patched light the controller shows now; nil when the patch has none to mirror.
    var bluetoothLightFixture: UUID? {
        session.prefs.bluetoothLight.mirroredFixture(in: patch, library: library)
    }

    /// The Bluetooth light is on, its controller is connected and a patched light is mirrored: with
    /// Lights on, the show is on a real light even without any DMX interface.
    var bluetoothLightReady: Bool {
        session.prefs.bluetoothLight.enabled && bluetoothLight.isConnected && bluetoothLightFixture != nil
    }

    /// Connects the engine's mirror and the Bluetooth link to the saved settings and the saved
    /// patch. Called at start, after every saved patch and after every change in Setup. With the
    /// light off the engine has no sink and the link does not touch Bluetooth.
    func applyBluetoothLight() {
        let settings = session.prefs.bluetoothLight
        let service = bluetoothLight
        // Called on the engine queue for every frame: `offer` only keeps the newest colour.
        let offer: @Sendable (RGB8) -> Void = { color in service.offer(color) }
        engine.setMirror(fixture: bluetoothLightFixture, sink: settings.enabled ? offer : nil)
        bluetoothLight.configure(
            enabled: settings.enabled, deviceID: settings.deviceID.flatMap { UUID(uuidString: $0) }, deviceName: settings.deviceName)
    }

    // MARK: Setup

    /// Turning the light on for the first time is what makes macOS ask for Bluetooth.
    func setBluetoothLightEnabled(_ on: Bool) {
        updateBluetoothLight { $0.enabled = on }
    }

    /// The controller to drive, remembered by its identifier on this Mac (the name is only shown).
    func chooseBluetoothLight(_ device: BluetoothLightService.Device) {
        updateBluetoothLight {
            $0.deviceID = device.id.uuidString
            $0.deviceName = device.name
        }
    }

    /// The patched light to mirror; nil picks the rope.
    func setBluetoothLightFixture(_ id: UUID?) {
        updateBluetoothLight { $0.fixtureID = id }
    }

    /// A test colour from Setup, shown for two seconds in place of the show. Blackout always wins:
    /// nothing is shown while it is on.
    func testBluetoothLight(_ color: RGB8) {
        guard !snapshot.blackout else { return }
        bluetoothLight.flashTestColor(color)
    }

    private func updateBluetoothLight(_ change: (inout BluetoothLightSettings) -> Void) {
        var settings = session.prefs.bluetoothLight
        change(&settings)
        session.setBluetoothLight(settings)
        applyBluetoothLight()
    }
}
