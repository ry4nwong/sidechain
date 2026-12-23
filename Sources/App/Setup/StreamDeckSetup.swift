import SwiftUI
import SidechainControl
import SidechainEngine

private let small = Font.system(size: 12)
private let note = Font.system(size: 11.5)

/// Setup → Controller: the Stream Deck block (status, on/off, brightness, what each key does).
struct StreamDeckSetup: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        StreamDeckLink(deck: model.streamDeck)
    }
}

/// The Stream Deck section, drawn from plain values: the switch beside the title, the status under
/// it, the brightness and the keys. Each key of the picture is a dropdown: any function on any key.
struct StreamDeckPanel: View {
    let enabled: Bool
    let status: String
    let statusIcon: String
    let statusColor: Color
    /// Key brightness in percent.
    let brightness: Int
    /// What each key does.
    let keys: StreamDeckKeys
    /// What is in the way, in plain words; nil when nothing is.
    let problem: String?
    let setEnabled: (Bool) -> Void
    let setBrightness: (Int) -> Void
    let setKeys: (StreamDeckKeys) -> Void

    var body: some View {
        SetupSection {
            SectionLabel("Stream Deck")
            Spacer()
            // The title names it: the switch stands alone, and is read out with its full name.
            Toggle(isOn: Binding(get: { enabled }, set: setEnabled)) { EmptyView() }
                .accessibilityLabel(String(localized: "Use the Stream Deck"))
        } content: {
            Label(status, systemImage: statusIcon).font(small).foregroundStyle(statusColor)
            if let problem {
                Text(problem).font(note).foregroundStyle(Theme.warn).fixedSize(horizontal: false, vertical: true)
            }
            brightnessRow
            keyEditor
            MoreInfo {
                Text("Quit the Elgato Stream Deck app while using Sidechain: only one app can use the deck at a time.")
                Text(
                    "Pads play the scenes of the bank on screen and show their names and colors. Flash and Build → Drop act while held; releasing Build → Drop starts the Drop."
                )
                Text("Choose what each key does: any function can go on any key, on several keys, or a key can stay empty.")
            }
        }
    }

    private var brightnessRow: some View {
        HStack(spacing: 10) {
            Text("Key brightness").font(small).frame(width: 150, alignment: .leading)
            Slider(
                value: Binding(get: { Double(brightness) }, set: { setBrightness(Int(($0 / 5).rounded()) * 5) }),
                in: brightnessRange
            )
            .frame(width: 220)
            .accessibilityLabel("Key brightness")
            .accessibilityValue(brightnessText)
            Text(brightnessText).font(small).monospacedDigit().foregroundStyle(Theme.secondary)
        }
        .disabled(!enabled)
    }

    private var brightnessRange: ClosedRange<Double> {
        let range = Preferences.streamDeckBrightnessRange
        return Double(range.lowerBound)...Double(range.upperBound)
    }

    /// The percent sign stays out of the localized text: there it would be a format character.
    private var brightnessText: String { "\(brightness) %" }

    /// The keys, drawn like the deck: three rows of five. Each one opens the list of functions.
    private var keyEditor: some View {
        VStack(alignment: .leading, spacing: Theme.Space.tight) {
            HStack {
                Text("Keys").font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.secondary)
                Spacer()
                Button(String(localized: "Reset keys")) { setKeys(.standard) }
                    .disabled(keys == .standard)
                    .help("Puts every function back on the key Sidechain starts with.")
            }
            ForEach(0..<StreamDeckMK2.rows, id: \.self) { row in
                HStack(spacing: Theme.Space.tight) {
                    ForEach(0..<StreamDeckMK2.columns, id: \.self) { column in
                        if let key = StreamDeckMK2.keyIndex(row: row, column: column) {
                            Dropdown(
                                options: [StreamDeckRole?.none] + StreamDeckRole.all.map { StreamDeckRole?.some($0) },
                                selection: Binding(
                                    get: { keys.role(key: key) },
                                    set: { role in
                                        var next = keys
                                        next.set(role, key: key)
                                        setKeys(next)
                                    }),
                                label: Self.name,
                                title: String(localized: "Key \(String(describing: key + 1))")
                            )
                            .frame(maxWidth: .infinity)
                            .opacity(keys.role(key: key) == nil ? 0.6 : 1)
                        }
                    }
                }
            }
        }
    }

    /// What a key is for, as the list and the key say it; an empty key is "Empty".
    static func name(_ role: StreamDeckRole?) -> String {
        switch role {
        case nil: return String(localized: "Empty")
        case let .pad(index): return String(localized: "Pad \(String(describing: index + 1))")
        case .bank: return String(localized: "Bank")
        case .auto: return String(localized: "Auto")
        case .flash: return String(localized: "Flash (hold)")
        case .buildDrop: return String(localized: "Build → Drop (hold)")
        case .firstBeat: return String(localized: "First beat")
        case .playPause: return String(localized: "Play / Pause")
        case .lights: return String(localized: "Lights on/off")
        case .stop: return "Stop"
        case .blackout: return "Blackout"
        }
    }
}

/// Reads the app's state for `StreamDeckPanel`. Observes the deck itself, so plugging it in redraws
/// only this block.
private struct StreamDeckLink: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var deck: StreamDeckService

    var body: some View {
        StreamDeckPanel(
            enabled: model.prefs.streamDeckEnabled, status: statusText, statusIcon: statusIcon, statusColor: statusColor,
            brightness: model.prefs.streamDeckBrightness, keys: model.prefs.streamDeckKeys, problem: problem,
            setEnabled: { model.setStreamDeckEnabled($0) }, setBrightness: { model.setStreamDeckBrightness($0) },
            setKeys: { model.setStreamDeckKeys($0) })
    }

    // MARK: Status

    private var statusText: String {
        switch deck.status {
        case .off: return String(localized: "Off")
        case .notFound: return String(localized: "Not found")
        case let .connected(serial, firmware):
            var parts = [String(localized: "Connected"), "MK.2"]
            if let serial { parts.append(String(localized: "serial \(serial)")) }
            if let firmware { parts.append(String(localized: "firmware \(firmware)")) }
            return parts.joined(separator: " · ")
        case let .unavailable(code):
            if code == StreamDeckService.exclusiveAccess { return String(localized: "In use by another app") }
            if code == StreamDeckService.notPermitted { return String(localized: "macOS did not allow access") }
            let hex = String(UInt32(bitPattern: code), radix: 16)
            return String(localized: "Found, but could not be opened (0x\(hex))")
        }
    }

    private var statusIcon: String {
        switch deck.status {
        case .connected: return "checkmark.circle.fill"
        case .unavailable: return "exclamationmark.triangle.fill"
        case .off, .notFound: return "cable.connector.slash"
        }
    }

    private var statusColor: Color {
        switch deck.status {
        case .connected: return deck.elgatoAppRunning ? Theme.warn : Theme.good
        case .unavailable: return Theme.warn
        case .off, .notFound: return Theme.tertiary
        }
    }

    /// What is in the way, in plain words; nil when nothing is.
    private var problem: String? {
        switch deck.status {
        case let .unavailable(code):
            if code == StreamDeckService.notPermitted {
                return String(
                    localized:
                        "macOS did not let Sidechain read the Stream Deck. Allow Sidechain in System Settings › Privacy & Security › Input Monitoring, then switch the Stream Deck off and on here."
                )
            }
            return String(
                localized:
                    "Another app is using the Stream Deck. Quit the Elgato Stream Deck app: Sidechain connects by itself a few seconds later.")
        case .connected:
            guard deck.elgatoAppRunning else { return nil }
            return String(
                localized:
                    "The Elgato Stream Deck app is running: it also draws on the keys and reacts to every press. Quit it.")
        case .off:
            return nil
        case .notFound:
            guard deck.elgatoAppRunning else { return nil }
            return String(localized: "The Elgato Stream Deck app is running. Quit it before you plug the deck in.")
        }
    }
}
