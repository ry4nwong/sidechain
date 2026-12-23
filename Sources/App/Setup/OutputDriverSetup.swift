import SwiftUI
import SidechainOutput
import SidechainEngine

private let note = Font.system(size: 11.5)

/// The DMX output tab: the cable, then the Bluetooth light.
struct OutputSetup: View {
    var body: some View {
        SetupSections {
            OutputDriverSetup()
            SectionRule()
            BluetoothLightSetup()
        }
    }
}

/// The USB to DMX cable: which device and which universe of the patch it sends.
struct OutputDriverSetup: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var live: LiveState
    @State private var devices: [String] = []

    var body: some View {
        OutputDriverPanel(
            output: model.prefs.output,
            devices: devices,
            diagnosis: live.snapshot.output.diagnosis,
            setOutput: { model.setOutput($0) },
            refreshDevices: { devices = OpenDMX.candidateDevices() }
        )
        .onAppear { devices = OpenDMX.candidateDevices() }
    }
}

/// The output block, drawn from plain values: one line of what the cable is, its two controls,
/// what the driver reports, and the long explanation closed under "More info".
struct OutputDriverPanel: View {
    let output: OutputSettings
    /// Serial devices found on this Mac.
    let devices: [String]
    let diagnosis: [String]
    let setOutput: (OutputSettings) -> Void
    let refreshDevices: () -> Void

    private func update(_ change: (inout OutputSettings) -> Void) {
        var s = output
        change(&s)
        setOutput(s)
    }

    var body: some View {
        SetupSection {
            SectionLabel("DMX output")
        } content: {
            Group {
                summary("A USB to DMX cable without its own processor (an \"Open DMX\" cable), such as the DSD TECH SH-RS09B.")
                serialControls(
                    path: output.openDMX.devicePath, universe: output.openDMX.universe,
                    setPath: { path in update { $0.openDMX.devicePath = path } },
                    setUniverse: { universe in update { $0.openDMX.universe = universe } })
                ForEach(diagnosis, id: \.self) { line in
                    Text(line).font(note).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                }
                MoreInfo {
                    Text(
                        "The cable shows up on the Mac as a serial device (/dev/cu.usbserial-…) through macOS's own FTDI driver. The Mac makes the DMX signal itself: from the first time the lights are turned on, the cable keeps sending the last frame for as long as Sidechain is open (black while the lights are off). Before that, and when Sidechain quits, the line is silent and each fixture does whatever it does without DMX."
                    )
                    Text("Choosing another device or universe turns the lights off: turn them back on when you're ready.")
                }
            }
        }
    }

    /// One line under the title: what the cable is.
    private func summary(_ text: String.LocalizationValue) -> some View {
        Text(String(localized: text)).font(.system(size: 12)).foregroundStyle(Theme.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// The device (a /dev/cu.usbserial-* port) and the universe it sends.
    private func serialControls(
        path: String?, universe: Int?, setPath: @escaping (String?) -> Void, setUniverse: @escaping (Int?) -> Void
    ) -> some View {
        // The saved device stays in the list while it is unplugged.
        let listed = devices + (path.map { devices.contains($0) ? [] : [$0] } ?? [])
        return HStack(alignment: .bottom, spacing: 14) {
            FieldColumn("Device") {
                Dropdown(
                    options: [""] + listed,
                    selection: Binding(get: { path ?? "" }, set: { p in setPath(p.isEmpty ? nil : p) }),
                    label: { p in
                        if p.isEmpty { return String(localized: "Automatic (first found)") }
                        return devices.contains(p) ? p : String(localized: "\(String(describing: p)) · disconnected")
                    },
                    title: String(localized: "Device")
                )
                .frame(width: 320)
            }
            Button(action: refreshDevices) {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            FieldColumn("Patch universe") {
                Dropdown(
                    options: [-1, 0, 1],
                    selection: Binding(get: { universe ?? -1 }, set: { u in setUniverse(u < 0 ? nil : u) }),
                    label: { u in
                        u < 0 ? String(localized: "The patch's lowest") : String(localized: "Universe \(String(describing: u))")
                    },
                    title: String(localized: "Patch universe")
                )
                .frame(width: 200)
            }
        }
    }
}
