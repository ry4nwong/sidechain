import SwiftUI
import RaysOutput
import RaysEngine

/// Output protocol choice. Art-Net stays the default; its node list and cable helper follow below.
struct OutputDriverSetup: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var live: LiveState
    @State private var ipText = ""
    @State private var ipError: String?
    @State private var devices: [String] = []

    private var output: OutputSettings { model.prefs.output }

    private func update(_ change: (inout OutputSettings) -> Void) {
        var s = output
        change(&s)
        model.setOutput(s)
    }

    var body: some View {
        Panel {
            VStack(alignment: .leading, spacing: 10) {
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
                default:
                    Text("Art-Net to an ENTTEC ODE MK3 or other Art-Net nodes, with automatic discovery.")
                        .font(.system(size: 11.5)).foregroundStyle(Theme.tertiary)
                }
                ForEach(live.snapshot.network.diagnosis.filter { _ in output.driverID != ArtNetController.driverID }, id: \.self) { line in
                    Text(line).font(.system(size: 11.5)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .onAppear {
            ipText = output.sacn.unicastIP?.description ?? ""
            devices = DMXUSBPro.candidateDevices()
        }
    }

    @ViewBuilder private var sacn: some View {
        SegmentedChoice(
            options: [SACNDriver.Mode.multicast, .unicast],
            selection: Binding(get: { output.sacn.mode }, set: { m in update { $0.sacn.mode = m } })
        ) { $0 == .multicast ? String(localized: "Multicast") : String(localized: "Unicast") }
        .frame(width: 240)
        if output.sacn.mode == .unicast {
            HStack {
                TextField("Receiver IP", text: $ipText).textFieldStyle(.roundedBorder).frame(width: 200)
                    .onSubmit(applyIP)
                Button("Use", action: applyIP)
            }
            if let ipError { Text(ipError).foregroundStyle(Theme.bad).font(.system(size: 12)) }
        }
        HStack(spacing: 16) {
            Stepper(
                "Priority \(String(describing: output.sacn.priority))",
                value: Binding(
                    get: { Int(output.sacn.priority) }, set: { v in update { $0.sacn.priority = UInt8(min(200, max(0, v))) } }), in: 0...200
            )
            Picker(
                "Numbering",
                selection: Binding(
                    get: { output.sacn.universeOffset }, set: { v in update { $0.sacn.universeOffset = v } })
            ) {
                Text("Art-Net 0 → sACN 1 (common convention)").tag(1)
                Text("Art-Net 1 → sACN 1 (same number)").tag(0)
            }
            .frame(width: 380)
        }
        Text(
            "Source name “\(String(describing: output.sacn.sourceName))”. Multicast goes out on the Mac's default network interface. sACN has no discovery: RAYS can't tell whether a receiver is listening. Experimental, not yet tested on hardware."
        )
        .font(.system(size: 11.5)).foregroundStyle(Theme.tertiary).fixedSize(horizontal: false, vertical: true)
    }

    private func applyIP() {
        guard let ip = IPv4Address(string: ipText), !ip.isUnspecified, !ip.isLoopback else {
            ipError = String(localized: "Invalid IPv4 address."); return
        }
        ipError = nil
        update { $0.sacn.unicastIP = ip }
    }

    @ViewBuilder private var usbPro: some View {
        serialDevicePicker(output.dmxUSBPro.devicePath) { path in update { $0.dmxUSBPro.devicePath = path } }
        patchUniversePicker(output.dmxUSBPro.universe) { universe in update { $0.dmxUSBPro.universe = universe } }
        Text(
            "ENTTEC DMX USB Pro and compatible interfaces (DMXking ultraDMX Pro/Micro) through macOS's FTDI serial driver: one universe. Experimental, not yet tested on hardware. For a cable without a processor (ENTTEC Open DMX USB), choose Open DMX cable."
        )
        .font(.system(size: 11.5)).foregroundStyle(Theme.tertiary).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var openDMX: some View {
        serialDevicePicker(output.openDMX.devicePath) { path in update { $0.openDMX.devicePath = path } }
        patchUniversePicker(output.openDMX.universe) { universe in update { $0.openDMX.universe = universe } }
        Text(
            "Open DMX cables (ENTTEC Open DMX USB, DSD TECH SH-RS09B and other FTDI cables without a processor) through macOS's FTDI serial driver. The Mac makes the DMX signal itself: from the first time the output is turned on, the cable keeps sending the last frame for as long as RAYS is open (black while the output is off). Before that, and when RAYS quits, the line is silent and each fixture does whatever it does without DMX."
        )
        .font(.system(size: 11.5)).foregroundStyle(Theme.tertiary).fixedSize(horizontal: false, vertical: true)
        Text(
            "Experimental: written from the DMX512 standard and not yet tested on hardware. The timing of the signal depends on macOS's FTDI driver, so lights may flicker or not respond. A DMX USB Pro and an Open DMX cable look the same in the device list: choose the type you have."
        )
        .font(.system(size: 11.5)).foregroundStyle(Theme.warn).fixedSize(horizontal: false, vertical: true)
    }

    /// Serial device choice shared by the USB outputs: both kinds appear as /dev/cu.usbserial-*.
    private func serialDevicePicker(_ path: String?, set: @escaping (String?) -> Void) -> some View {
        HStack {
            Picker("Device", selection: Binding(get: { path ?? "" }, set: { p in set(p.isEmpty ? nil : p) })) {
                Text("Automatic (first found)").tag("")
                ForEach(devices, id: \.self) { Text($0).tag($0) }
                if let path, !devices.contains(path) { Text("\(String(describing: path)) · disconnected").tag(path) }
            }
            .frame(width: 380)
            Button {
                devices = DMXUSBPro.candidateDevices()
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
        }
    }

    private func patchUniversePicker(_ universe: Int?, set: @escaping (Int?) -> Void) -> some View {
        Picker("Patch universe", selection: Binding(get: { universe ?? -1 }, set: { u in set(u < 0 ? nil : u) })) {
            Text("The patch's lowest").tag(-1)
            ForEach(0...1, id: \.self) { Text("Art-Net universe \(String(describing: $0))").tag($0) }
        }
        .frame(width: 260)
    }
}
