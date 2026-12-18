import SwiftUI
import RaysOutput
import RaysEngine

private let note = Font.system(size: 11.5)

/// Output protocol choice. Art-Net stays the default; its node list and cable helper follow below.
struct OutputDriverSetup: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var live: LiveState
    @State private var devices: [String] = []

    var body: some View {
        OutputDriverPanel(
            output: model.prefs.output,
            devices: devices,
            diagnosis: live.snapshot.network.diagnosis,
            setOutput: { model.setOutput($0) },
            refreshDevices: { devices = DMXUSBPro.candidateDevices() }
        )
        .onAppear { devices = DMXUSBPro.candidateDevices() }
    }
}

/// The output block, drawn from plain values: the protocol, its few controls, one line of what it
/// is for, and the long explanation closed under "More info".
struct OutputDriverPanel: View {
    let output: OutputSettings
    /// Serial devices found on this Mac.
    let devices: [String]
    let diagnosis: [String]
    let setOutput: (OutputSettings) -> Void
    let refreshDevices: () -> Void

    @State private var ipText = ""
    @State private var ipError: String?

    private func update(_ change: (inout OutputSettings) -> Void) {
        var s = output
        change(&s)
        setOutput(s)
    }

    var body: some View {
        Panel {
            VStack(alignment: .leading, spacing: 12) {
                SectionLabel("DMX output")
                SegmentedChoice(
                    options: [ArtNetController.driverID, SACNDriver.driverID, DMXUSBProDriver.driverID, OpenDMXDriver.driverID],
                    selection: Binding(get: { output.driverID }, set: { id in update { $0.driverID = id } })
                ) { id in
                    switch id {
                    case SACNDriver.driverID: return "sACN (E1.31)"
                    case DMXUSBProDriver.driverID: return "DMX USB Pro"
                    case OpenDMXDriver.driverID: return String(localized: "Open DMX cable")
                    default: return "Art-Net"
                    }
                }
                .frame(width: 500)
                .help("Changing protocol turns the output off: turn it back on when you're ready.")
                switch output.driverID {
                case SACNDriver.driverID: sacn
                case DMXUSBProDriver.driverID: usbPro
                case OpenDMXDriver.driverID: openDMX
                default: summary("Art-Net to an ENTTEC ODE MK3 or other Art-Net nodes, with automatic discovery.")
                }
                ForEach(diagnosis.filter { _ in output.driverID != ArtNetController.driverID }, id: \.self) { line in
                    Text(line).font(note).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear { ipText = output.sacn.unicastIP?.description ?? "" }
    }

    /// One line under the protocol: what it is for.
    private func summary(_ text: String.LocalizationValue) -> some View {
        Text(String(localized: text)).font(.system(size: 12)).foregroundStyle(Theme.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// One line of caution, where the output has not been proven on hardware.
    private func caution(_ text: String.LocalizationValue) -> some View {
        Label(String(localized: text), systemImage: "exclamationmark.triangle")
            .font(note).foregroundStyle(Theme.warn).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var sacn: some View {
        summary("sACN (E1.31) to receivers on the network.")
        HStack(alignment: .bottom, spacing: 14) {
            FieldColumn("Sent as") {
                SegmentedChoice(
                    options: [SACNDriver.Mode.multicast, .unicast],
                    selection: Binding(get: { output.sacn.mode }, set: { m in update { $0.sacn.mode = m } })
                ) { $0 == .multicast ? String(localized: "Multicast") : String(localized: "Unicast") }
                .frame(width: 200)
            }
            FieldColumn("Numbering") {
                Dropdown(
                    options: [1, 0],
                    selection: Binding(get: { output.sacn.universeOffset }, set: { v in update { $0.sacn.universeOffset = v } }),
                    label: {
                        $0 == 1
                            ? String(localized: "Art-Net 0 → sACN 1 (common convention)")
                            : String(localized: "Art-Net 1 → sACN 1 (same number)")
                    },
                    title: String(localized: "Numbering")
                )
                .frame(width: 300)
            }
            Stepper(
                "Priority \(String(describing: output.sacn.priority))",
                value: Binding(
                    get: { Int(output.sacn.priority) }, set: { v in update { $0.sacn.priority = UInt8(min(200, max(0, v))) } }), in: 0...200
            )
            .font(.system(size: 12))
        }
        if output.sacn.mode == .unicast {
            HStack {
                TextField("Receiver IP", text: $ipText).fieldStyle().frame(width: 200)
                    .onSubmit(applyIP)
                Button("Use", action: applyIP)
            }
            if let ipError { Text(ipError).foregroundStyle(Theme.bad).font(.system(size: 12)) }
        }
        caution("Experimental: not yet tested on hardware.")
        MoreInfo {
            Text(
                "Source name “\(String(describing: output.sacn.sourceName))”. Multicast goes out on the Mac's default network interface. sACN has no discovery: RAYS can't tell whether a receiver is listening. Experimental, not yet tested on hardware."
            )
        }
    }

    private func applyIP() {
        guard let ip = IPv4Address(string: ipText), !ip.isUnspecified, !ip.isLoopback else {
            ipError = String(localized: "Invalid IPv4 address."); return
        }
        ipError = nil
        update { $0.sacn.unicastIP = ip }
    }

    @ViewBuilder private var usbPro: some View {
        summary("For an ENTTEC DMX USB Pro or a compatible interface: one universe.")
        serialControls(
            path: output.dmxUSBPro.devicePath, universe: output.dmxUSBPro.universe,
            setPath: { path in update { $0.dmxUSBPro.devicePath = path } },
            setUniverse: { universe in update { $0.dmxUSBPro.universe = universe } })
        caution("Experimental: not yet tested on hardware.")
        MoreInfo {
            Text(
                "ENTTEC DMX USB Pro and compatible interfaces (DMXking ultraDMX Pro/Micro) through macOS's FTDI serial driver: one universe. Experimental, not yet tested on hardware. For a cable without a processor (ENTTEC Open DMX USB), choose Open DMX cable."
            )
        }
    }

    @ViewBuilder private var openDMX: some View {
        summary("For a USB to DMX cable without its own processor, such as the DSD TECH SH-RS09B or the ENTTEC Open DMX USB.")
        serialControls(
            path: output.openDMX.devicePath, universe: output.openDMX.universe,
            setPath: { path in update { $0.openDMX.devicePath = path } },
            setUniverse: { universe in update { $0.openDMX.universe = universe } })
        caution("Experimental: not yet tested on a real cable, so lights may flicker or not respond.")
        MoreInfo {
            Text(
                "Open DMX cables (ENTTEC Open DMX USB, DSD TECH SH-RS09B and other FTDI cables without a processor) through macOS's FTDI serial driver. The Mac makes the DMX signal itself: from the first time the output is turned on, the cable keeps sending the last frame for as long as RAYS is open (black while the output is off). Before that, and when RAYS quits, the line is silent and each fixture does whatever it does without DMX."
            )
            Text(
                "Experimental: written from the DMX512 standard and not yet tested on hardware. The timing of the signal depends on macOS's FTDI driver, so lights may flicker or not respond. A DMX USB Pro and an Open DMX cable look the same in the device list: choose the type you have."
            )
        }
    }

    /// The device and the universe it sends, shared by the USB outputs: both kinds appear as
    /// /dev/cu.usbserial-*.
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
                        u < 0 ? String(localized: "The patch's lowest") : String(localized: "Art-Net universe \(String(describing: u))")
                    },
                    title: String(localized: "Patch universe")
                )
                .frame(width: 200)
            }
        }
    }
}
