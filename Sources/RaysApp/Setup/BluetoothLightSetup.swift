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
        BluetoothLightLink(light: model.bluetoothLight)
    }
}

/// Reads the app's state for `BluetoothLightPanel`. Observes the link itself, so a status change
/// redraws only this block.
private struct BluetoothLightLink: View {
    @EnvironmentObject private var model: AppModel
    /// In Setup this is the change-only snapshot: enough for lights, Blackout, Stop and the master.
    @EnvironmentObject private var live: LiveState
    @ObservedObject var light: BluetoothLightService

    var body: some View {
        let settings = model.prefs.bluetoothLight
        let choices = BluetoothLightSettings.mirrorChoices(in: model.patch, library: model.library)
        let mirrored = model.bluetoothLightFixture
        let automatic = BluetoothLightSettings().mirroredFixture(in: model.patch, library: model.library)
        func name(_ id: UUID?) -> String? { choices.first { $0.id == id }?.label }
        return BluetoothLightPanel(
            enabled: settings.enabled,
            status: light.status,
            hold: light.isConnected ? .some(BluetoothLightHold.reason(hasLight: mirrored != nil, snapshot: live.snapshot)) : nil,
            devices: light.devices,
            chosenDevice: settings.deviceID.flatMap { UUID(uuidString: $0) },
            isFinding: light.isFinding,
            canFind: light.canFind,
            lights: choices.map { .init(id: $0.id, name: $0.label) },
            // A saved light that left the patch is mirrored as Automatic, and shown as that.
            savedLight: choices.contains { $0.id == settings.fixtureID } ? settings.fixtureID : nil,
            mirroredName: name(mirrored),
            automaticName: name(automatic),
            offersChoice: settings.offersMirrorChoice(in: model.patch, library: model.library),
            canTest: light.isConnected,
            blackout: live.snapshot.blackout,
            setEnabled: { model.setBluetoothLightEnabled($0) },
            find: { light.find() },
            use: { model.chooseBluetoothLight($0) },
            setLight: { model.setBluetoothLightFixture($0) },
            test: { model.testBluetoothLight($0) })
    }
}

/// The Bluetooth light block, drawn from plain values.
struct BluetoothLightPanel: View {
    struct MirrorLight: Identifiable, Equatable {
        let id: UUID
        let name: String
    }

    let enabled: Bool
    let status: BluetoothLightService.Status
    /// Outer nil: not connected, so nothing to say about the show. Inner nil: the show is on the light.
    let hold: BluetoothLightHold??
    let devices: [BluetoothLightService.Device]
    let chosenDevice: UUID?
    let isFinding: Bool
    let canFind: Bool
    /// The patched lights that could be mirrored.
    let lights: [MirrorLight]
    /// The saved choice; nil is Automatic.
    let savedLight: UUID?
    /// The light on the controller now; nil when none is mirrored.
    let mirroredName: String?
    /// The light Automatic picks; nil when it finds none.
    let automaticName: String?
    /// More than one light could be mirrored (`BluetoothLightSettings.offersMirrorChoice`).
    let offersChoice: Bool
    let canTest: Bool
    let blackout: Bool
    let setEnabled: (Bool) -> Void
    let find: () -> Void
    let use: (BluetoothLightService.Device) -> Void
    let setLight: (UUID?) -> Void
    let test: (RGB8) -> Void

    /// Find was pressed since this block appeared: an empty list then means "none heard".
    @State private var searched = false

    var body: some View {
        Panel {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    SectionLabel("Bluetooth light")
                    Spacer()
                    // The title names it: the switch stands alone, and is read out with its full name.
                    Toggle(isOn: Binding(get: { enabled }, set: setEnabled)) { EmptyView() }
                        .accessibilityLabel(String(localized: "Mirror a light over Bluetooth"))
                }
                BluetoothLightStatusLine(status: status)
                if enabled, let hold { BluetoothLightShowLine(hold: hold) }
                if enabled {
                    finder
                    mirror
                    tests
                    MoreInfo {
                        Text("Close the phone app while RAYS uses the light: the controller accepts one connection at a time.")
                        Text(
                            "If Bluetooth drops, the light keeps its last colour until RAYS reconnects. Blackout cannot reach it during that time."
                        )
                        Text("The light follows Lights on, Blackout, Stop and the faders like every other light.")
                    }
                } else {
                    Text(
                        "For an LED strip or rope with an ELK-BLEDOM Bluetooth controller (the kind the duoCo Strip and Lotus Lantern phone apps use). It shows the colour of one light of the rig, with or without a DMX interface."
                    )
                    .font(note).foregroundStyle(Theme.tertiary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: The controller

    @ViewBuilder private var finder: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Button {
                    searched = true
                    find()
                } label: {
                    Label("Find", systemImage: "magnifyingglass")
                }
                .disabled(isFinding || !canFind)
                if isFinding { ProgressView().controlSize(.small) }
            }
            ForEach(devices) { device in
                BluetoothLightDeviceRow(device: device, chosen: device.id == chosenDevice) { use(device) }
            }
            if !devices.isEmpty {
                Text("The strongest one is usually the one in the room.")
                    .font(note).foregroundStyle(Theme.tertiary)
            } else if searched, !isFinding {
                Text("No controller heard. Plug the light in, close its phone app and press Find again.")
                    .font(note).foregroundStyle(Theme.warn).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: The mirrored light

    /// Which patched light the controller shows: a plain line when there is nothing to choose.
    @ViewBuilder private var mirror: some View {
        if offersChoice {
            FieldColumn("Shows the colour of") {
                Dropdown(
                    options: [UUID?.none] + lights.map { UUID?.some($0.id) },
                    selection: Binding(get: { savedLight }, set: setLight),
                    label: lightName,
                    title: String(localized: "Shows the colour of")
                )
                .frame(width: 300)
            }
        } else if let name = mirroredName {
            Label(String(localized: "Shows the colour of \(name)"), systemImage: "arrow.triangle.branch")
                .font(small).foregroundStyle(Theme.secondary)
        }
        if mirroredName == nil {
            Text("No light to mirror yet: load “Rope only” in Setup › Lights, or choose a light above.")
                .font(note).foregroundStyle(Theme.warn).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func lightName(_ id: UUID?) -> String {
        if let id { return lights.first { $0.id == id }?.name ?? "" }
        guard let name = automaticName else { return String(localized: "Automatic") }
        return String(localized: "Automatic (\(name))")
    }

    // MARK: Test colours

    /// Red, green and blue on the light for two seconds each, in place of the show.
    private var tests: some View {
        HStack(spacing: 8) {
            Text("Test").font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.secondary)
            swatch(String(localized: "Red"), RGB8(r: 255, g: 0, b: 0))
            swatch(String(localized: "Green"), RGB8(r: 0, g: 255, b: 0))
            swatch(String(localized: "Blue"), RGB8(r: 0, g: 0, b: 255))
            Text(blackout ? String(localized: "Blackout on") : String(localized: "2 seconds each"))
                .font(note).foregroundStyle(blackout ? Theme.warn : Theme.tertiary)
        }
        // Blackout always wins: no test colour while it is on.
        .disabled(!canTest || blackout)
    }

    private func swatch(_ name: String, _ color: RGB8) -> some View {
        Button {
            test(color)
        } label: {
            HStack(spacing: 6) {
                Circle().fill(Color(red: Double(color.r) / 255, green: Double(color.g) / 255, blue: Double(color.b) / 255))
                    .frame(width: 9, height: 9)
                Text(name)
            }
        }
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
    let hold: BluetoothLightHold?

    var body: some View {
        Label(text, systemImage: hold == nil ? "play.circle.fill" : "moon.fill")
            .font(small).foregroundStyle(hold == nil ? Theme.good : Theme.warn)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var text: String {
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
