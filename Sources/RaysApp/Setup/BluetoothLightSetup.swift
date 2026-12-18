import SwiftUI
import RaysCore
import RaysOutput
import RaysEngine

private let small = Font.system(size: 12)
private let note = Font.system(size: 11.5)

/// Setup → DMX output: the Bluetooth light block (on/off, status, the controller, the mirrored
/// light, test colours).
struct BluetoothLightSetup: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        BluetoothLightPanel(light: model.bluetoothLight)
    }
}

/// Observes the link itself, so a status change redraws only this block.
private struct BluetoothLightPanel: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var light: BluetoothLightService

    private var enabled: Bool { model.prefs.bluetoothLight.enabled }

    var body: some View {
        Panel {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    SectionLabel("Bluetooth light")
                    Spacer()
                }
                Toggle(
                    String(localized: "Mirror a light over Bluetooth"),
                    isOn: Binding(get: { enabled }, set: { model.setBluetoothLightEnabled($0) })
                )
                .font(small)
                BluetoothLightStatusLine(status: light.status)
                if enabled, light.isConnected { BluetoothLightShowLine() }
                if enabled {
                    BluetoothLightFinder(light: light, chosen: chosen)
                    BluetoothLightMirrorPicker()
                    BluetoothLightTest(light: light)
                    BluetoothLightNotes()
                } else {
                    Text(
                        "For an LED strip or rope with an ELK-BLEDOM Bluetooth controller (the kind the duoCo Strip and Lotus Lantern phone apps use). It shows the colour of one light of the rig, with or without a DMX interface."
                    )
                    .font(note).foregroundStyle(Theme.tertiary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// The saved controller's identifier on this Mac.
    private var chosen: UUID? {
        model.prefs.bluetoothLight.deviceID.flatMap { UUID(uuidString: $0) }
    }
}

/// What the link is doing, in plain words.
private struct BluetoothLightStatusLine: View {
    let status: BluetoothLightService.Status

    var body: some View {
        Label(text, systemImage: icon).font(small).foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var text: String {
        switch status {
        case .off: return String(localized: "Off")
        case .bluetoothOff: return String(localized: "Bluetooth is switched off on this Mac")
        case .notAllowed:
            return String(
                localized: "RAYS is not allowed to use Bluetooth: allow it in System Settings › Privacy & Security › Bluetooth")
        case .unsupported: return String(localized: "Bluetooth is not available on this Mac")
        case .noDevice: return String(localized: "Choose your controller below")
        case let .searching(name):
            guard let name else {
                return String(localized: "Looking for the controller… (close the phone app if it is connected)")
            }
            return String(localized: "Looking for \(name)… (close the phone app if it is connected)")
        case let .connected(name):
            return name.isEmpty ? String(localized: "Connected") : String(localized: "Connected to \(name)")
        }
    }

    private var icon: String {
        switch status {
        case .connected: return "checkmark.circle.fill"
        case .bluetoothOff, .notAllowed, .unsupported: return "exclamationmark.triangle.fill"
        case .noDevice, .searching: return "dot.radiowaves.left.and.right"
        case .off: return "circle"
        }
    }

    private var color: Color {
        switch status {
        case .connected: return Theme.good
        case .bluetoothOff, .notAllowed, .unsupported: return Theme.warn
        case .noDevice, .searching: return Theme.secondary
        case .off: return Theme.tertiary
        }
    }
}

/// Connected is not the same as lit: whether the show reaches the light now, or what keeps it dark
/// and what to press (`BluetoothLightHold`).
private struct BluetoothLightShowLine: View {
    @EnvironmentObject private var model: AppModel
    /// In Setup this is the change-only snapshot: enough for lights, Blackout, Stop and the master.
    @EnvironmentObject private var live: LiveState

    var body: some View {
        let hold = BluetoothLightHold.reason(hasLight: model.bluetoothLightFixture != nil, snapshot: live.snapshot)
        Label(text(hold), systemImage: hold == nil ? "play.circle.fill" : "moon.fill")
            .font(small).foregroundStyle(hold == nil ? Theme.good : Theme.warn)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func text(_ hold: BluetoothLightHold?) -> String {
        switch hold {
        case nil: return String(localized: "The show is on the light.")
        case .noLight:
            return String(localized: "Dark: no light of the rig is mirrored. Load “Laser + rope” or “Rope only” in Setup › Lights.")
        case .lightsNotConfirmed:
            return String(localized: "Dark until the lights are confirmed: tick the confirmation in Setup › Lights and save.")
        case .lightsOff:
            return String(localized: "Dark because Lights are off: close Setup and press Space.")
        case .blackout: return String(localized: "Dark because Blackout is on.")
        case .masterAtZero: return String(localized: "Dark because the master fader is at zero.")
        case .stopped: return String(localized: "Dark because no scene is playing: press a pad or Play.")
        }
    }
}

/// The Find button and the controllers it heard.
private struct BluetoothLightFinder: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var light: BluetoothLightService
    let chosen: UUID?
    /// Find was pressed since this block appeared: an empty list then means "none heard".
    @State private var searched = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Button {
                    searched = true
                    light.find()
                } label: {
                    Label("Find", systemImage: "magnifyingglass")
                }
                .disabled(light.isFinding || !light.canFind)
                if light.isFinding { ProgressView().controlSize(.small) }
            }
            ForEach(light.devices) { device in
                BluetoothLightDeviceRow(device: device, chosen: device.id == chosen) { model.chooseBluetoothLight(device) }
            }
            hint
        }
    }

    @ViewBuilder private var hint: some View {
        if !light.devices.isEmpty {
            Text("The strongest one is usually the one in the room.")
                .font(note).foregroundStyle(Theme.tertiary)
        } else if searched, !light.isFinding {
            Text("No controller heard. Plug the light in, close its phone app and press Find again.")
                .font(note).foregroundStyle(Theme.warn).fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct BluetoothLightDeviceRow: View {
    let device: BluetoothLightService.Device
    let chosen: Bool
    let use: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "lightbulb").foregroundStyle(chosen ? Theme.good : Theme.secondary).frame(width: 18)
            Text(verbatim: device.name).font(.system(size: 13, weight: .semibold))
            // A unit, not a sentence: the same in every language.
            Text(verbatim: "\(device.signal) dBm").font(small).monospacedDigit().foregroundStyle(Theme.secondary)
            Spacer()
            if chosen {
                Label("In use", systemImage: "checkmark.circle.fill").font(small).foregroundStyle(Theme.good)
            } else {
                Button("Use", action: use)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.control).fill(Theme.panelRaised))
    }
}

/// Which patched light the controller shows.
private struct BluetoothLightMirrorPicker: View {
    @EnvironmentObject private var model: AppModel

    /// Patched lights with a colour to show.
    private var lights: [PatchedFixture] {
        let profiles = model.patch.library(base: model.library)
        return model.patch.fixtures.filter { (profiles.profile(id: $0.profileID)?.rgbSegmentCount ?? 0) > 0 }
    }

    var body: some View {
        let lights = lights
        let saved = model.prefs.bluetoothLight.fixtureID
        // A saved light that left the patch is mirrored as Automatic, and shown as that.
        let shown: UUID? = lights.contains { $0.id == saved } ? saved : nil
        VStack(alignment: .leading, spacing: 6) {
            Picker(
                String(localized: "Light to mirror"),
                selection: Binding(get: { shown }, set: { model.setBluetoothLightFixture($0) })
            ) {
                Text("Automatic (the rope)").tag(UUID?.none)
                ForEach(lights) { fixture in
                    Text(verbatim: fixture.label).tag(UUID?.some(fixture.id))
                }
            }
            .frame(width: 380)
            if model.bluetoothLightFixture == nil {
                Text("No light to mirror yet: load “Rope only” in Setup › Lights, or choose a light above.")
                    .font(note).foregroundStyle(Theme.warn).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Red, green and blue on the light for two seconds each, in place of the show.
private struct BluetoothLightTest: View {
    @EnvironmentObject private var model: AppModel
    /// In Setup this is the change-only snapshot: enough for Blackout.
    @EnvironmentObject private var live: LiveState
    @ObservedObject var light: BluetoothLightService

    var body: some View {
        let blackout = live.snapshot.blackout
        HStack(spacing: 8) {
            Text("Test for 2 seconds").font(small)
            Button("Red") { model.testBluetoothLight(RGB8(r: 255, g: 0, b: 0)) }
            Button("Green") { model.testBluetoothLight(RGB8(r: 0, g: 255, b: 0)) }
            Button("Blue") { model.testBluetoothLight(RGB8(r: 0, g: 0, b: 255)) }
            if blackout { Text("Blackout on").font(note).foregroundStyle(Theme.warn) }
        }
        .buttonStyle(.bordered)
        // Blackout always wins: no test colour while it is on.
        .disabled(!light.isConnected || blackout)
    }
}

private struct BluetoothLightNotes: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Close the phone app while RAYS uses the light: the controller accepts one connection at a time.")
            Text("If Bluetooth drops, the light keeps its last colour until RAYS reconnects. Blackout cannot reach it during that time.")
            Text("The light follows Lights on, Blackout, Stop and the faders like every other light.")
        }
        .font(note).foregroundStyle(Theme.tertiary).fixedSize(horizontal: false, vertical: true)
    }
}
